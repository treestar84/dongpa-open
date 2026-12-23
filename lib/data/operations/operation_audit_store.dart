import 'dart:io';
import '../persistence/paths.dart';
import 'dart:convert';
import 'dart:math';
import 'package:sqflite/sqflite.dart';
import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import '../../domain/orders/order_account_scope.dart';

/// Closed vocabulary: never persist HTTP bodies, credentials or exception text.
enum OperationStage {
  closeSession,
  orderSession,
  verificationSession,
  closeTick,
  orderTick,
  verificationTick,
  costs,
  outcomes,
  reconciliation,
  settlementPreview,
  settlement,
  costRecheck,
  fills,
  costMatching,
  verificationEvidence,
  costEvidence,
  lineDisposition,
  cashMovement,
  missedDayRecovery,
}

enum OperationEvent {
  started,
  succeeded,
  failed,
  stopped,
  disposed,
  background,
  completed,
  cancelled,
}

enum OperationFailure {
  orderResultUnknown,
  network,
  authentication,
  broker,
  contract,
  storage,
  review,
  unexpected,
}

OperationFailure operationFailure(Object error) => switch (error) {
  KisOrderResultUnknownError() ||
  OrderResultUnknownError() => OperationFailure.orderResultUnknown,
  NetworkError() => OperationFailure.network,
  KisAuthError() || KiwoomAuthError() => OperationFailure.authentication,
  KisApiError() || KiwoomApiError() => OperationFailure.broker,
  ParseError() ||
  FormatException() ||
  SettlementReviewRequired() => OperationFailure.contract,
  StorageError() || DatabaseException() => OperationFailure.storage,
  BusinessError() => OperationFailure.review,
  _ => OperationFailure.unexpected,
};

String newAuditRunId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class OperationAuditStore {
  OperationAuditStore({
    required this.database,
    required this.scope,
    this.limit = 100000,
  });
  final Future<Database> Function() database;
  final Future<OrderAccountScope?> Function() scope;
  final int limit;

  Future<void> record({
    required String runId,
    required OperationStage stage,
    required OperationEvent event,
    OperationFailure? failure,
    String? date,
    int? count,
    int? elapsedMs,
    String? evidenceId,
  }) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(runId) ||
        limit < 1 ||
        (evidenceId != null &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(evidenceId)) ||
        (count != null && count < 0) ||
        (elapsedMs != null && elapsedMs < 0)) {
      throw const StorageError('운용 기록 형식 오류');
    }
    if (date != null) parseTradingDate(date);
    final account = await scope();
    if (account == null) throw const StorageError('운용 기록 계좌가 없습니다.');
    final db = await database();
    await db.transaction((tx) async {
      final seq = await tx.insert('operation_audit_events', {
        'scope': account.key,
        'run_id': runId,
        'at': DateTime.now().toUtc().toIso8601String(),
        'stage': stage.name,
        'event': event.name,
        'failure': failure?.name,
        'trading_date': date,
        'row_count': count,
        'elapsed_ms': elapsedMs,
        'evidence_id': evidenceId,
      });
      // Bounded diagnostics only. Financial evidence is never pruned here.
      if (seq > limit) {
        await tx.delete(
          'operation_audit_events',
          where: 'seq <= ?',
          whereArgs: [seq - limit],
        );
      }
    });
  }

  Future<List<Map<String, Object?>>> recent({int count = 100}) async {
    final account = await scope();
    if (account == null) return [];
    return (await database()).query(
      'operation_audit_events',
      where: 'scope = ?',
      whereArgs: [account.key],
      orderBy: 'seq DESC',
      limit: count.clamp(1, limit),
    );
  }

  Future<List<Map<String, Object?>>> orderEvents(
    DateTime start,
    DateTime end,
  ) async {
    final account = await scope();
    if (account == null) return [];
    return (await database()).query(
      'operation_audit_events',
      where: 'scope = ? AND at >= ? AND at < ? AND stage IN (?, ?)',
      whereArgs: [
        account.key,
        start.toUtc().toIso8601String(),
        end.toUtc().toIso8601String(),
        'orderSession',
        'orderTick',
      ],
      orderBy: 'seq DESC',
      limit: 20,
    );
  }

  /// Explicitly requested summary export excludes account scope and raw facts.
  Future<String> exportFile() async {
    final path = await AppPaths.operationAuditExportFile();
    await File(path).writeAsString(await exportSummary(), flush: true);
    return path;
  }

  Future<String> exportSummary() async {
    final account = await scope();
    final rows = await recent(count: limit);
    return const JsonEncoder.withIndent('  ').convert({
      'version': 1,
      'broker': account?.broker.name,
      'environment': account?.environment,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'retentionLimitAcrossAccounts': limit,
      'note':
          '종료 없는 시작 기록은 중단 가능성을 뜻하며 성공을 증명하지 않습니다. 원장·API 계약 검증 완료를 뜻하지 않습니다.',
      'events': [
        for (final row in rows.reversed)
          Map<String, Object?>.from(row)..remove('scope'),
      ],
    });
  }
}

/// Start is durable before work; success is durable only after work completes.
Future<T> auditedOperation<T>(
  OperationAuditStore audit,
  OperationStage stage,
  Future<T> Function() work, {
  String? date,
  int Function(T)? count,
  String? Function(T)? evidenceId,
  bool Function()? active,
}) async {
  final id = newAuditRunId();
  await audit.record(
    runId: id,
    stage: stage,
    event: OperationEvent.started,
    date: date,
  );
  final watch = Stopwatch()..start();
  try {
    final result = await work();
    await audit.record(
      runId: id,
      stage: stage,
      event: active != null && !active()
          ? OperationEvent.cancelled
          : OperationEvent.succeeded,
      date: date,
      elapsedMs: watch.elapsedMilliseconds,
      count: count?.call(result),
      evidenceId: evidenceId?.call(result),
    );
    return result;
  } catch (error) {
    // A storage failure must remain visible; do not pretend this was logged.
    await audit.record(
      runId: id,
      stage: stage,
      event: OperationEvent.failed,
      date: date,
      elapsedMs: watch.elapsedMilliseconds,
      failure: operationFailure(error),
    );
    rethrow;
  }
}
