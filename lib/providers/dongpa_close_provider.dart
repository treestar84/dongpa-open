import 'package:sqflite/sqflite.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/error.dart';
import '../core/date_format.dart';
import '../core/trading_date.dart';
import '../data/operations/operation_audit_store.dart';
import '../data/dongpa/dongpa_operating_store.dart';
import '../data/orders/broker_cost_reader.dart';
import '../domain/broker/broker_types.dart';
import '../domain/dongpa/dongpa_settlement.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../domain/dongpa/dongpa_sell_logic.dart';
import 'broker_provider.dart';
import 'dongpa_operating_provider.dart';
import 'regime_provider.dart';
import 'kis_provider.dart';
import 'kiwoom_provider.dart';
import 'dongpa_automation_provider.dart';

typedef RecoverUnsubmittedDays =
    Future<int> Function({
      required String checkpointId,
      required String throughDate,
      required bool periodReviewed,
      required bool Function() active,
    });

/// Cancels an in-flight recovery permanently; foreground return does not resume it.
final dongpaRecoveryStopEpochProvider = StateProvider<int>((_) => 0);

/// Human reviews the period once; each financial day is still proven and
/// committed individually. This workflow never resolves a submission gateway.
final dongpaMissedDayRecoveryProvider = Provider<RecoverUnsubmittedDays>((ref) {
  ref.watch(orderAccountScopeProvider);
  ref.watch(dongpaEffectiveConfigProvider);
  var current = true;
  ref.onDispose(() => current = false);
  return ({
    required checkpointId,
    required throughDate,
    required periodReviewed,
    required active,
  }) async {
    if (!periodReviewed) {
      throw const BusinessError('누락 기간의 증권사 주문·체결 내역을 먼저 확인하세요.');
    }
    final store = ref.read(dongpaOperatingStoreProvider);
    final stopEpoch = ref.read(dongpaRecoveryStopEpochProvider);
    final repo = await ref.read(activeBrokerRepositoryProvider.future);
    if (repo == null || repo.isMock) {
      throw const BusinessError('실계좌 조회 연결이 필요합니다.');
    }
    bool allowed() =>
        current &&
        ref.read(dongpaRecoveryStopEpochProvider) == stopEpoch &&
        active() &&
        !ref.read(dongpaAutomationProvider).running &&
        !ref.read(dongpaCloseControllerProvider).running;
    void check() {
      if (!allowed()) {
        throw const BusinessError('복구가 중지되었거나 자동 주문·일말 세션이 실행 중입니다.');
      }
    }

    check();
    final opening = await store.latest();
    if (opening?.id != checkpointId) {
      throw const BusinessError('확인 중 원장이 바뀌었습니다.');
    }
    final through = parseTradingDate(throughDate);
    final now = ref.read(orderClockProvider)();
    if (throughDate.compareTo(dateCompact(lastCompletedOperatingDay(now))) >
        0) {
      throw const BusinessError('아직 마감하지 않은 날은 복구할 수 없습니다.');
    }
    var day = nextTradingDay(
      parseTradingDate(opening!.state.asOf),
      NyseCalendarStore.holidays,
    );
    var total = 0;
    while (!day.isAfter(through)) {
      total++;
      day = nextTradingDay(day, NyseCalendarStore.holidays);
    }
    if (total == 0 || total > 20) {
      throw const BusinessError('1~20 거래일 단위로 복구하세요. 긴 공백은 실제 원장 재확인이 필요합니다.');
    }
    final audit = ref.read(operationAuditStoreProvider);
    for (var i = 0; i < total; i++) {
      check();
      final report = await ref
          .read(orderReconciliationServiceProvider)
          .run(repo, force: true);
      if (report == null || report.queryFailed || report.requiresHalt) {
        throw const BusinessError('전체 계좌 대사가 미확인입니다. 복구를 중단했습니다.');
      }
      check();
      final point = (await store.latest())!;
      await store.verifyUnsubmittedRecoveryPeriod(
        expectedCheckpointId: point.id,
        throughDate: throughDate,
      );
      final plan = await prepareDongpaOperatingPlan(ref, store);
      final archived = await store.pendingArchivedPlan();
      if (archived == null || archived.checkpointId != point.id) {
        throw const BusinessError('복구 계획 보존에 실패했습니다.');
      }
      for (final line in plan.lines) {
        check();
        await auditedOperation(
          audit,
          OperationStage.lineDisposition,
          () => line.side == 'buy'
              ? store.confirmBuyNotSubmitted(
                  expectedCheckpointId: point.id,
                  expectedPlanId: archived.id,
                  brokerHistoryChecked: true,
                )
              : store.confirmSellNotSubmitted(
                  expectedCheckpointId: point.id,
                  expectedPlanId: archived.id,
                  lineId: line.id,
                  brokerHistoryChecked: true,
                ),
          date: plan.tradingDate,
          evidenceId: (id) => id,
        );
      }
      check();
      await runDongpaClose(ref, allowed);
      final closed = await store.latest();
      if (closed?.state.asOf != plan.tradingDate) {
        throw const BusinessError('누락일 정산이 완료되지 않았습니다.');
      }
    }
    return total;
  };
});

final brokerCostReaderProvider = FutureProvider<BrokerCostReader>((ref) async {
  final scope = await ref.watch(orderAccountScopeProvider.future);
  if (scope == null) throw const BusinessError('계좌 설정을 확인하세요.');
  switch (scope.broker) {
    case BrokerId.kis:
      final client = await ref.watch(kisClientProvider.future);
      if (client == null) throw const BusinessError('KIS 연결 설정이 없습니다.');
      return KisCostReader(client);
    case BrokerId.kiwoom:
      final client = await ref.watch(kiwoomClientProvider.future);
      if (client == null) throw const BusinessError('키움 연결 설정이 없습니다.');
      return KiwoomCostReader(client);
  }
});

/// Opt-in app foreground session. Dependencies never include a submission repository.
final dongpaCloseControllerProvider =
    StateNotifierProvider<DongpaCloseController, DongpaCloseView>((ref) {
      ref.watch(orderAccountScopeProvider);
      ref.watch(dongpaEffectiveConfigProvider);
      return DongpaCloseController(
        (active) => runDongpaClose(ref, active),
        audit: ref.watch(operationAuditStoreProvider),
      );
    });

Future<String> runDongpaClose(Ref ref, bool Function() active) async {
  final audit = ref.read(operationAuditStoreProvider);
  final scope = await ref.read(orderAccountScopeProvider.future);
  final store = ref.read(dongpaOperatingStoreProvider);
  final config = await ref.read(dongpaEffectiveConfigProvider.future);
  final reader = await ref.read(brokerCostReaderProvider.future);
  for (final closed in await store.recentClosedDays()) {
    if (!active()) throw const BusinessError('세션이 중지되었습니다.');
    final rows = await auditedOperation(
      audit,
      OperationStage.costs,
      () => reader.fetch(closed.date),
      date: closed.date,
      count: (rows) => rows.length,
    );
    if (!active()) throw const BusinessError('세션이 중지되었습니다.');
    await store.saveCostBatch(
      expectedScope: scope!.key,
      date: closed.date,
      rows: rows,
      fetchedAt: ref.read(orderClockProvider)(),
    );
    await auditedOperation(
      audit,
      OperationStage.costRecheck,
      () => store.verifyClosedCosts(
        expectedScope: scope.key,
        rows: rows,
        checkpointId: closed.id,
      ),
      date: closed.date,
    );
  }
  final basis = await store.closeBasis(config);
  if (basis == null) return '정산할 다음 거래일의 마감을 기다립니다.';
  if (!active()) throw const BusinessError('세션이 중지되었습니다.');
  final rows = await auditedOperation(
    audit,
    OperationStage.costs,
    () => reader.fetch(basis.date),
    date: basis.date,
    count: (rows) => rows.length,
  );
  final outcomes = await auditedOperation(
    audit,
    OperationStage.outcomes,
    () => reader.fetchOutcomes(basis.date),
    date: basis.date,
    count: (rows) => rows.length,
  );
  final fetchedAt = ref.read(orderClockProvider)();
  if (!active() ||
      (await ref.read(orderAccountScopeProvider.future))?.key != scope?.key) {
    throw const BusinessError('조회 중 계좌/세션이 바뀌었습니다.');
  }
  final id = await store.saveCostBatch(
    expectedScope: basis.scope,
    date: basis.date,
    rows: rows,
    outcomes: outcomes,
    fetchedAt: fetchedAt,
  );
  final repo = await ref.read(activeBrokerRepositoryProvider.future);
  if (repo == null || repo.isMock) {
    throw const BusinessError('실제 계좌 조회 연결을 확인하세요.');
  }
  await auditedOperation(audit, OperationStage.reconciliation, () async {
    final report = await ref
        .read(orderReconciliationServiceProvider)
        .run(repo, force: true);
    if (report == null || report.queryFailed) {
      throw const BusinessError('계좌 대사가 실패했습니다.');
    }
    return report;
  });

  if (!active() ||
      (await ref.read(orderAccountScopeProvider.future))?.key != scope?.key ||
      operatingDigest(
            (await ref.read(dongpaEffectiveConfigProvider.future)).toJson(),
          ) !=
          operatingDigest(config.toJson())) {
    throw const BusinessError('정산 중 계좌/설정/세션이 바뀌었습니다.');
  }
  final result = await auditedOperation(
    audit,
    OperationStage.settlement,
    () => store.settleFromBroker(
      expectedCheckpointId: basis.checkpointId,
      batchId: id,
      config: config,
      active: active,
    ),
    date: basis.date,
    evidenceId: (result) => result.id,
  );
  if (ref.exists(dongpaOperatingCheckpointProvider)) {
    ref.invalidate(dongpaOperatingCheckpointProvider);
  }
  if (ref.exists(dongpaOperatingPlanProvider)) {
    ref.invalidate(dongpaOperatingPlanProvider);
  }
  if (ref.exists(dongpaPendingArchivedPlanProvider)) {
    ref.invalidate(dongpaPendingArchivedPlanProvider);
  }
  final fees =
      (result.payload['automaticClose'] as Map)['settlement']['feesUsd'];
  return '${result.state.asOf} 일말 확정 · 비용 \$$fees · 현금 \$${result.state.cash.toStringAsFixed(2)} · ${result.state.holdingQty}주. 주문을 전송하지 않았습니다.';
}

class DongpaCloseView {
  const DongpaCloseView({
    this.running = false,
    this.busy = false,
    this.message = '자동 확인은 정지 상태입니다.',
  });
  final bool running, busy;
  final String message;
}

class DongpaCloseController extends StateNotifier<DongpaCloseView> {
  DongpaCloseController(
    this.run, {
    this.interval = const Duration(minutes: 5),
    this.stopOnError = false,
    this.audit,
    this.auditStage = OperationStage.closeSession,
    this.failureMessage = '비용 조회·일말 확인 실패. 원장을 변경하지 않았는지 저장 기록을 다시 확인하세요.',
  }) : super(const DongpaCloseView());
  final Future<String> Function(bool Function() active) run;
  final Duration interval;
  final bool stopOnError;
  final OperationAuditStore? audit;
  final OperationStage auditStage;
  String? _auditSession;
  Future<void> _auditPending = Future.value();
  Future<void> get auditPending => _auditPending;
  final String failureMessage;
  Timer? _timer;
  int _epoch = 0;
  bool _busy = false, _disposed = false;
  Future<void> start({bool repeat = true}) async {
    if (_busy || state.running || _disposed) return;
    final epoch = ++_epoch;
    state = DongpaCloseView(running: true, message: '비용·마감 조건 확인 중…');
    _auditSession = newAuditRunId();
    try {
      await audit?.record(
        runId: _auditSession!,
        stage: auditStage,
        event: OperationEvent.started,
      );
    } catch (_) {
      if (!_disposed && epoch == _epoch) {
        state = const DongpaCloseView(
          message: '운용 로그를 저장하지 못해 시작하지 않았습니다. 저장 공간을 확인하세요.',
        );
      }
      return;
    }
    if (_disposed || epoch != _epoch || !state.running) return;
    if (repeat) _timer = Timer.periodic(interval, (_) => unawaited(tick()));
    await tick();
    if (!repeat && !_disposed && epoch == _epoch) {
      stop(reason: OperationEvent.completed);
    }
  }

  Future<void> tick() async {
    if (_busy || _disposed || !state.running) return;
    _busy = true;
    final epoch = _epoch;
    state = DongpaCloseView(running: true, busy: true, message: state.message);
    try {
      bool active() => !_disposed && epoch == _epoch && state.running;
      final message = audit == null
          ? await run(active)
          : await auditedOperation(
              audit!,
              switch (auditStage) {
                OperationStage.orderSession => OperationStage.orderTick,
                OperationStage.verificationSession =>
                  OperationStage.verificationTick,
                _ => OperationStage.closeTick,
              },
              () => run(active),
              active: active,
            );
      if (!_disposed && epoch == _epoch) {
        state = DongpaCloseView(running: true, message: message);
      }
    } catch (e) {
      if (!_disposed && epoch == _epoch) {
        state = DongpaCloseView(
          running: true,
          message: e is AppError
              ? e.message
              : e is SettlementReviewRequired
              ? e.reason
              : failureMessage,
        );
      }
      if ((stopOnError || e is StorageError || e is DatabaseException) &&
          !_disposed &&
          epoch == _epoch) {
        stop();
      }
    } finally {
      _busy = false;
    }
  }

  void stop({
    bool notify = true,
    OperationEvent reason = OperationEvent.stopped,
  }) {
    if (!_disposed && state.running) _recordStop(reason);
    ++_epoch;
    _timer?.cancel();
    _timer = null;
    final epoch = _epoch;
    void publish() {
      if (!_disposed && epoch == _epoch) {
        state = DongpaCloseView(message: state.message);
      }
    }

    if (notify) {
      publish();
    } else {
      scheduleMicrotask(publish);
    }
  }

  void _recordStop(OperationEvent reason) {
    final session = _auditSession;
    if (audit == null || session == null) return;
    final epoch = _epoch + 1;
    _auditPending = audit!
        .record(runId: session, stage: auditStage, event: reason)
        .catchError((Object error) {
          if (!_disposed && _epoch == epoch) {
            state = const DongpaCloseView(
              message: '세션은 중지했으나 종료 로그 저장에 실패했습니다. 저장 공간과 이전 기록을 확인하세요.',
            );
          }
        });
  }

  @override
  void dispose() {
    if (state.running) _recordStop(OperationEvent.disposed);
    _disposed = true;
    ++_epoch;
    _timer?.cancel();
    super.dispose();
  }
}
