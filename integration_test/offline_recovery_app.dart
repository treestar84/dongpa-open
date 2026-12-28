// Test-only entry point. Never imports production main or reads credentials.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/bigloop/bigloop_store.dart';
import 'package:trade_bot/data/dongpa/dongpa_rehearsal_store.dart';
import 'package:trade_bot/data/operations/operation_audit_store.dart';
import 'package:trade_bot/data/orders/cancellation_journal.dart';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/data/policy/account_policy_documents.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_rehearsal.dart';
import 'package:trade_bot/domain/dongpa/rehearsal_report.dart';
import 'package:trade_bot/domain/orders/manual_order_approval.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/providers/dongpa_automation_provider.dart';
import 'package:trade_bot/providers/dongpa_rehearsal_provider.dart';

class _NoHttp extends HttpOverrides {
  int attempts = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('Offline recovery QA forbids HTTP');
  }
}

void check(bool value, String name) {
  if (!value) throw StateError(name);
}

// Exercise the same SQLite file as the isolated journal below. A real process
// stop must revoke the virtual clock without losing or repeating a receipt.
Future<Map<String, Object?>> _rehearsal(Database db, String? prior) async {
  final store = DongpaRehearsalStore(() async => db);
  final before = await store.latest();
  final controller = DongpaRehearsalController(
    store,
    interval: const Duration(hours: 1),
  );
  await controller.initialize();
  if (prior == null) {
    check(before == null, 'rehearsal_clean_start');
    await controller.create(RehearsalScenario.normal);
    await controller.start();
    final view = controller.state.requireValue;
    final receipts = await db.query('dongpa_rehearsal_receipts');
    check(
      view.session!.status == 'running' &&
          view.session!.row['run_token'] != null &&
          view.session!.cursor == 0 &&
          view.report!.days.single.phase == RehearsalPhase.accepted &&
          receipts.isNotEmpty,
      'rehearsal_accepted_before_interruption',
    );
    // Intentionally leave this controller active until the driver force-stops
    // the QA process. The next scheduled tick is well beyond its timeout.
    return {'rehearsal': 'accepted', 'rehearsalReceipts': receipts.length};
  }
  final interrupted = prior == 'intent_committed';
  final recovered = controller.state.requireValue;
  final session = recovered.session!;
  check(
    before!.status == (interrupted ? 'running' : 'paused') &&
        before.id == session.id &&
        session.status == 'paused' &&
        session.row['run_token'] == null &&
        session.cursor == (interrupted ? 0 : 1) &&
        recovered.report!.next!.closing == interrupted,
    'rehearsal_restart_requires_explicit_resume',
  );
  final receipts = await db.query(
    'dongpa_rehearsal_receipts',
    orderBy: 'line_id',
  );
  await controller.advance();
  check(
    jsonEncode(await store.days(session.id)) == jsonEncode(recovered.days),
    'rehearsal_no_automatic_step',
  );
  if (interrupted) await controller.start(continuous: false);
  final settled = controller.state.requireValue;
  check(
    settled.session!.status == 'paused' &&
        settled.session!.cursor == 1 &&
        settled.report!.days.single.phase == RehearsalPhase.completed &&
        receipts.isNotEmpty &&
        jsonEncode(receipts) ==
            jsonEncode(
              await db.query('dongpa_rehearsal_receipts', orderBy: 'line_id'),
            ),
    'rehearsal_exactly_one_settlement',
  );
  controller.dispose();
  return {
    'rehearsal': interrupted ? 'resumed_once' : 'paused',
    'rehearsalReceipts': receipts.length,
    'rehearsalDays': settled.session!.cursor,
  };
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  zones.initializeTimeZones();
  final network = _NoHttp();
  HttpOverrides.global = network;
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('오프라인 강제 종료·복구 검증 · 실제 API 없음'))),
    ),
  );
  final root = await getApplicationSupportDirectory();
  final status = File('${root.path}/offline-recovery.json');
  Future<void> report(
    String phase, [
    Map<String, Object?> details = const {},
  ]) => status.writeAsString(
    jsonEncode({
      'phase': phase,
      ...details,
      'httpClientAttempts': network.attempts,
    }),
    flush: true,
  );
  try {
    final db = await AppDatabase.open(
      path: '${await getDatabasesPath()}/offline-recovery.db',
    );
    final scope = OrderAccountScope(
      broker: BrokerId.kis,
      accountId: 'a' * 64,
      environment: 'live',
    );
    final documents = AccountPolicyDocuments(
      scope: () async => scope,
      database: () async => db,
    );
    final audit = OperationAuditStore(
      database: () async => db,
      scope: () async => scope,
    );
    final tracked = SqliteTrackedOrderStore(
      enforceLiveCapitalSafety:
          false, // Isolate journal/settlement mechanics; guarded E2E is separate.
      scope: () async => scope,
      database: () async => db,
      legacyPath: () async => '${root.path}/absent-legacy.json',
    );
    final cancellations = CancellationJournal(
      Future.value(scope),
      () async => db,
    );
    const partialOrder = PendingOrder(
      orderNo: '90001',
      symbol: 'SOXL',
      exchange: 'AMEX',
      side: 'sell',
      qty: '5',
      remainingQty: '2',
      price: 42,
      orderTime: '154000',
      tradingDate: '20261005',
    );
    final prior = await status.exists()
        ? jsonDecode(await status.readAsString())['phase']
        : null;
    check(
      (await db.rawQuery('PRAGMA integrity_check')).single.values.single ==
          'ok',
      'sqlite_integrity',
    );
    final rehearsal = await _rehearsal(db, prior as String?);
    if (prior == null) {
      await documents.write('bigloop', BigLoopStore.emptyPolicy());
      final now = DateTime.utc(2026, 10, 5, 19, 40);
      final approval = ManualOrderApproval(
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: 'buy',
        qty: '2',
        price: '40',
        approvedAt: now,
      );
      // Use the real atomic approval+reservation+intent path. No broker is constructed.
      final order = TrackedOrder(
        id: 'offline-unknown',
        phase: OrderPhase.submitted,
        method: 'LOC',
        side: OrderSide.buy,
        qty: 2,
        price: 40,
        createdAt: now,
        tradingDate: '20261005',
        symbol: 'SOXL',
        exchange: 'AMEX',
        strategyId: 'dongpa_soxl',
      );
      await tracked.prepareApprovedSubmission(
        order,
        approval,
        now: now,
        funding: OrderFundingEvidence(
          availableCents: 100000,
          maxQty: 20,
          revision: await tracked.fundingRevision(),
        ),
      );
      await audit.record(
        runId: newAuditRunId(),
        stage: OperationStage.verificationTick,
        event: OperationEvent.started,
      );
      await cancellations.claim(partialOrder, 2, now);
      await report('intent_committed', rehearsal);
      // External driver force-stops the process after durable intent, before receipt.
      await Completer<void>().future;
    }
    check(
      (await documents.read('bigloop'))?['revision'] == 1,
      'account_policy_preserved',
    );
    final logs = await audit.recent();
    check(
      logs.length == 1 && logs.single['event'] == 'started',
      'interrupted_run_log_preserved',
    );
    final orders = await tracked.load();
    check(
      orders.length == 1 &&
          orders.single.orderNo == null &&
          orders.single.phase == OrderPhase.submitted,
      'unknown_intent_preserved',
    );
    check(
      (await tracked.heldCashReservations())['offline-unknown'] == 8000,
      'funds_still_reserved',
    );
    final priorCancel = (await cancellations.recent()).single;
    check(
      priorCancel['order_no'] == partialOrder.orderNo &&
          priorCancel['quantity'] == 2 &&
          priorCancel['receipt'] == null,
      'unconfirmed_cancel_preserved',
    );
    var cancelBlocked = false;
    try {
      await cancellations.claim(partialOrder, 2, DateTime.now());
    } on BusinessError catch (e) {
      cancelBlocked = e.message.contains('취소 결과 확인 중');
    }
    check(cancelBlocked, 'duplicate_cancel_blocked');
    var runs = 0;
    final controller = DongpaAutomationController(
      OrderExecutionPolicyStore(() async => db),
      (active) async {
        runs++;
        return 'unexpected';
      },
    );
    await controller.tick();
    check(
      !controller.state.running && controller.policy == null && runs == 0,
      'no_automatic_restart',
    );
    controller.dispose();
    // A second intent for the unresolved line must be rejected before any dispatch.
    var blocked = false;
    try {
      await tracked.prepareSubmission(
        TrackedOrder(
          id: 'offline-duplicate',
          phase: OrderPhase.submitted,
          method: 'LOC',
          side: OrderSide.buy,
          qty: 2,
          price: 40,
          createdAt: orders.single.createdAt,
          tradingDate: '20261005',
          symbol: 'SOXL',
          exchange: 'AMEX',
          strategyId: 'dongpa_soxl',
        ),
      );
    } on BusinessError catch (e) {
      blocked = e.message.contains('접수 결과를 확인하지 못한 주문');
    }
    check(blocked && (await tracked.load()).length == 1, 'duplicate_blocked');
    if (prior == 'intent_committed') {
      await db.transaction((tx) async {
        await tx.insert('order_execution_policy_active', {
          'scope': 'offline-uncommitted',
          'policy_id': 'not-a-grant',
          'session_id': 'not-a-session',
        });
        await tx.update(
          'account_policy_documents',
          {
            'payload': jsonEncode({
              ...BigLoopStore.emptyPolicy(),
              'revision': 999,
            }),
          },
          where: 'scope = ? AND name = ?',
          whereArgs: [scope.key, 'bigloop'],
        );
        await report('transaction_open', rehearsal);
        // External driver force-stops while the WAL transaction is uncommitted.
        await Completer<void>().future;
      });
    } else {
      check(prior == 'transaction_open', 'unexpected_stage');
      check(
        (await db.query(
          'order_execution_policy_active',
          where: 'scope = ?',
          whereArgs: ['offline-uncommitted'],
        )).isEmpty,
        'uncommitted_write_rolled_back',
      );
      await report('passed', {
        ...rehearsal,
        'schema': await db.getVersion(),
        'interruptedRunLogPreserved': true,
        'journalRows': orders.length,
        'heldCents': 8000,
        'automaticRuns': runs,
        'integrity': 'ok',
        'duplicateBlocked': blocked,
        'duplicateCancelBlocked': cancelBlocked,
        'unconfirmedCancelQuantity': priorCancel['quantity'],
        'uncommittedWriteRolledBack': true,
        'accountPolicyRolledBack': true,
      });
      await db.close();
    }
  } catch (e) {
    await report('failed', {'error': e.toString()});
  }
}
