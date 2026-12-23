// 재시작 대사 실행 서비스. 앱 시작·포그라운드 복귀 시 브로커 실상태와 로컬
// 감사 기록을 대사하고, 위험 델타(미기록 체결·결과불명)에는 HALT를 트립한다.
// 확인된 체결 상태만 동기화한다. 주문 자동 재전송·추정 회차 배정은 하지 않는다.

import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../domain/orders/broker_reservation.dart';
import 'resolve_submitted_reservations.dart';
import '../../domain/orders/broker_order_outcome.dart';
import '../account/resolve_unknown_orders.dart';
import 'broker_observation_store.dart';
import '../../core/logger.dart';
import '../../core/time.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/order_reconciliation.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';
import 'halt_switch.dart';
import 'tracked_order_store.dart';

/// 사람이 브로커 내역과 대조한 항목 키의 영속 목록(최근 [limit]건).
/// 같은 미기록 체결이 대사마다 반복 HALT를 트립하는 것을 막는다.
class ReconcileAckStore {
  const ReconcileAckStore({this.brokerScope, this.accountScope});

  final String? brokerScope;
  final Future<String?> Function()? accountScope;

  Future<String> _filePath() async => AppPaths.reconcileAckFile(
    brokerScope: accountScope == null ? brokerScope : await accountScope!(),
  );

  Future<Set<String>> load() async {
    final raw = await JsonStore.readEnvelopedList(await _filePath());
    if (raw == null) return const {};
    return raw.whereType<String>().toSet();
  }

  Future<void> addAll(Iterable<String> keys, {int limit = 200}) async {
    if (keys.isEmpty) return;
    final path = await _filePath();
    final existing = await load();
    final merged = [
      ...keys,
      ...existing.where((k) => !keys.contains(k)),
    ].take(limit).toList(growable: false);
    await JsonStore.writeEnvelopedList(path, merged);
  }
}

class OrderReconciliationService {
  OrderReconciliationService({
    required this.trackedStore,
    required this.ackStore,
    required this.halt,
    required this.observations,
    this.reviewedDongpaReady,
    DateTime Function()? clock,
  }) : _clock = clock ?? nowEt;

  final Future<bool> Function()? reviewedDongpaReady;
  final TrackedOrderStore trackedStore;
  final ReconcileAckStore ackStore;
  final HaltSwitch halt;
  final BrokerObservationStore observations;
  Future<ReconcileReport?>? _running;
  ReconcileReport? _lastReport;
  ReconcileReport? get lastReport => _lastReport;
  final DateTime Function() _clock;

  DateTime? _lastRunAt;

  /// resume 이벤트 연타로 브로커 API를 두드리지 않기 위한 최소 간격.
  static const Duration minInterval = Duration(minutes: 10);

  /// Coalesce resume/manual/submission requests; failed runs never advance
  /// the durable checkpoint and can be retried immediately.
  Future<ReconcileReport?> run(
    BrokerAccountRepository repo, {
    bool force = false,
  }) {
    if (repo.isMock) return Future.value(null);
    final running = _running;
    if (running != null) return running;
    final now = _clock();
    if (!force &&
        _lastRunAt != null &&
        _lastReport?.queryFailed == false &&
        !now.isBefore(_lastRunAt!) &&
        now.difference(_lastRunAt!) < minInterval) {
      return Future.value(_lastReport);
    }
    final task = _run(repo, now);
    _running = task;
    return task.whenComplete(() => _running = null);
  }

  /// Only new risk requires successful recent reconciliation. HALT and unknown
  /// order checks remain independent and still protect all submissions.
  Future<void> ensureReadyForBuy(
    BrokerAccountRepository repo, {
    String? strategyId,
  }) async {
    // The UI/resume cache is not a trading permit. External trades may have
    // changed the account since the last screen refresh.
    final report = await run(repo, force: true);
    final reviewed =
        strategyId == 'dongpa_soxl' &&
        report != null &&
        !report.queryFailed &&
        (await reviewedDongpaReady?.call() ?? false);
    if (report == null ||
        report.queryFailed ||
        report.requiresHalt ||
        report.byType(ReconcileDeltaType.reservationReview).isNotEmpty ||
        (!reviewed &&
            report.byType(ReconcileDeltaType.operationalReview).isNotEmpty) ||
        (!reviewed &&
            report.byType(ReconcileDeltaType.partialFill).isNotEmpty) ||
        report.byType(ReconcileDeltaType.orphanOrder).isNotEmpty) {
      final reason = report == null || report.queryFailed
          ? '계좌 조회에 실패해 신규 매수를 중단했습니다. 연결·인증을 확인하고 운용 감사에서 다시 조회하세요.'
          : report.byType(ReconcileDeltaType.reservationReview).isNotEmpty
          ? '예약 주문의 실제 전달·체결 연결이 미확인입니다. 한투 앱의 예약번호와 실제 주문 내역을 대조하고 계좌를 다시 조회하세요. 예약을 중복 접수하지 않습니다.'
          : report.requiresHalt
          ? '결과불명 주문 또는 확인하지 않은 거래가 있어 신규 매수를 중단했습니다. 증권사 체결·미체결과 운용 감사 내역을 대조하세요. 원인을 해결하기 전 HALT를 해제하지 마세요.'
          : report.byType(ReconcileDeltaType.operationalReview).isNotEmpty
          ? '회차·실제 잔액 확인 대기 때문에 신규 매수를 중단했습니다. 운용의 실제 회차·잔액 확인에서 현재 보유·비용·현금 배정을 대조하고 저장하세요. 내역 확인·원복·HALT 해제만으로 이 보류는 풀리지 않습니다.'
          : report.byType(ReconcileDeltaType.partialFill).isNotEmpty
          ? '부분 체결 확인 대기 때문에 신규 매수를 중단했습니다. 증권사에서 잔여 주문 종료와 실제 체결·비용을 확인하고 실제 회차·잔액을 다시 대조하세요.'
          : '동파 주문 기록과 연결되지 않은 미체결 주문이 있어 신규 매수를 중단했습니다. 증권사 미체결·접수번호·거래일을 운용 감사 기록과 대조하세요.';
      throw BusinessError(reason);
    }
  }

  /// Explicit human review of exact broker facts. This neither assigns strategy
  /// lots nor clears HALT, and cannot resolve a receipt-less submission.
  Future<void> acknowledgeFindings(ReconcileReport report) async {
    if (!identical(report, _lastReport) ||
        _running != null ||
        report.queryFailed) {
      throw const BusinessError('대사 내역이 변경되었습니다. 다시 조회하세요.');
    }
    await ackStore.addAll(
      report.findings.map((f) => f.ackKey).whereType<String>(),
    );
    _lastRunAt = null;
  }

  Future<ReconcileReport> _run(
    BrokerAccountRepository repo,
    DateTime now,
  ) async {
    List<TrackedOrder> tracked;
    Set<String> acked;
    List<FilledOrder> fills = [];
    List<PendingOrder> pending;
    List<ReconcileFinding> reviewHolds;
    BrokerObservation? previous;
    var reservations = <BrokerReservation>[];
    final reservationOutcomes = <BrokerOrderOutcome>[];
    try {
      tracked = await trackedStore.load();
      final operatingReviewed = await observations.reviewedOperatingFillKeys();
      acked = {...await ackStore.load(), ...operatingReviewed};
      final today = parseTradingDate(dateCompact(now));
      final checkpoint = await observations.checkpoint();
      var from = checkpoint == null
          ? today.subtract(const Duration(days: 29))
          : parseTradingDate(checkpoint).subtract(const Duration(days: 1));
      final reviewedDate = await observations.operatingReviewDate();
      if (reviewedDate != null &&
          parseTradingDate(reviewedDate).isBefore(from)) {
        from = parseTradingDate(reviewedDate);
      }
      // Unreviewed external fills and all partial fills need follow-up. They
      // may have no local TrackedOrder; carry their date across checkpoints.
      previous = await observations.latest();
      // Receipt dates use KIS reservation reception dates, not local approval
      // dates or exchange order dates. Keep unresolved receipts in the range.
      for (final r in previous?.reservations ?? const <BrokerReservation>[]) {
        if (matchReservation(
              r,
              fills: previous!.fills,
              pending: previous.pending,
              outcomes: previous.reservationOutcomes,
            ).kind ==
            ReservationMatchKind.unresolved) {
          final date = parseTradingDate(r.actualOrderDate ?? r.receiptDate);
          if (date.isBefore(from)) from = date;
        }
      }
      for (final fill in previous?.fills ?? const <FilledOrder>[]) {
        if ((double.parse(fill.filledQty) < double.parse(fill.ordQty) &&
                !operatingReviewed.contains(reconcileKeyForFill(fill))) ||
            (!isKnownBrokerFill(tracked, fill) &&
                !acked.contains(reconcileKeyForFill(fill)))) {
          final date = parseTradingDate(fill.tradingDate!);
          if (date.isBefore(from)) from = date;
        }
      }
      for (final order in tracked.where(
        (o) =>
            o.phase == OrderPhase.submitted ||
            o.phase == OrderPhase.partiallyFilled,
      )) {
        final date = parseTradingDate(order.tradingDate);
        if (date.isBefore(from)) from = date;
      }
      // This is an operational bound, NOT an assertion of broker retention.
      // Never silently discard a longer offline gap or old open order.
      if (from.isAfter(today) || today.difference(from).inDays >= 90) {
        throw const BusinessError(
          '미확인 기간이 90일 이상이거나 기기 날짜가 과거입니다. 브로커 내역과 기존 주문을 수동 확인해야 합니다.',
        );
      }
      if (repo is BrokerReservationReader) {
        var receiptFrom = from.subtract(const Duration(days: 1));
        for (final r in previous?.reservations ?? const <BrokerReservation>[]) {
          if (r.actualOrderNo == null && !r.cancelledBeforeForwarding) {
            final date = parseTradingDate(r.receiptDate);
            if (date.isBefore(receiptFrom)) receiptFrom = date;
          }
        }
        final receiptTo = dateCompact(
          now.toUtc().add(const Duration(hours: 9)),
        );
        reservations = List.of(
          await (repo as BrokerReservationReader).getReservations(
            fromDate: dateCompact(receiptFrom),
            toDate: receiptTo,
          ),
        );
        requireReservationContinuity(
          previous?.reservations ?? const [],
          reservations,
        );
        // Retain prior forwarded identities even if no longer listed; normal
        // fills/pending/outcome evidence still decides their actual lifecycle.
        final keys = reservations.map((r) => r.key).toSet();
        reservations.addAll(
          (previous?.reservations ?? const <BrokerReservation>[]).where(
            (r) =>
                r.actualOrderNo != null &&
                !keys.contains(r.key) &&
                r.filledQty < r.qty &&
                matchReservation(
                      r,
                      fills: previous!.fills,
                      pending: previous.pending,
                      outcomes: previous.reservationOutcomes,
                    ).kind !=
                    ReservationMatchKind.actualOrderTerminated,
          ),
        );
        for (final r in reservations) {
          if (r.actualOrderDate != null &&
              parseTradingDate(r.actualOrderDate!).isBefore(from)) {
            from = parseTradingDate(r.actualOrderDate!);
          }
        }
        if (today.difference(from).inDays >= 90) {
          throw const BusinessError(
            '예약의 실제 주문일이 90일 이상 전입니다. 전체 거래 내역을 사람이 확인해야 합니다.',
          );
        }
        final dates = reservations
            .where(
              (r) =>
                  r.symbol == 'SOXL' &&
                  r.exchange == 'AMEX' &&
                  r.actualOrderDate != null &&
                  r.filledQty == 0,
            )
            .map((r) => r.actualOrderDate!)
            .toSet();
        for (final date in dates) {
          if (date.compareTo(dateCompact(from)) < 0 ||
              date.compareTo(dateCompact(today)) > 0) {
            throw const BusinessError(
              '예약의 실제 주문일이 조회 범위 밖입니다. 전체 주문 내역을 확인하세요.',
            );
          }
          final outcomes = await (repo as BrokerReservationReader)
              .getReservationOutcomes(date);
          reservationOutcomes.addAll(
            outcomes.where(
              (o) => reservations.any(
                (r) =>
                    r.symbol == 'SOXL' &&
                    r.exchange == 'AMEX' &&
                    r.actualOrderDate == o.date &&
                    r.actualOrderNo == o.orderNo &&
                    r.side == o.side &&
                    r.qty == o.qty &&
                    r.price == double.tryParse(o.price),
              ),
            ),
          );
        }
      }
      for (
        var start = from;
        !start.isAfter(today);
        start = start.add(const Duration(days: 7))
      ) {
        var end = start.add(const Duration(days: 6));
        if (end.isAfter(today)) end = today;
        fills.addAll(
          await repo.getFilledOrders(
            fromDate: dateCompact(start),
            toDate: dateCompact(end),
          ),
        );
      }
      pending = await repo.getPendingOrders();
      final balance = await repo.getBalance();
      final observation = BrokerObservation(
        fromDate: dateCompact(from),
        toDate: dateCompact(today),
        observedAt: now,
        balance: balance,
        fills: fills,
        pending: pending,
        reservations: reservations,
        reservationsChecked: repo is BrokerReservationReader,
        reservationOutcomes: reservationOutcomes,
      );
      // A complete response cannot silently erase or reduce previously seen
      // executions inside the queried range. Corrections require review.
      for (final old in previous?.fills ?? const <FilledOrder>[]) {
        if (old.tradingDate!.compareTo(dateCompact(from)) < 0) continue;
        final matches = fills
            .where(
              (f) =>
                  f.tradingDate == old.tradingDate &&
                  f.orderNo == old.orderNo &&
                  f.symbol == old.symbol &&
                  f.exchange == old.exchange &&
                  f.side == old.side,
            )
            .toList();
        if (matches.length != 1 ||
            double.tryParse(matches.single.ordQty) !=
                double.parse(old.ordQty) ||
            (double.tryParse(matches.single.filledQty) ?? -1) <
                double.parse(old.filledQty)) {
          throw const BusinessError(
            '이전에 확인한 체결이 누락되거나 수량이 감소했습니다. 브로커 정정·조회 범위를 확인하세요.',
          );
        }
      }
      // Validate every row before changing lifecycle state or the checkpoint.
      BrokerObservation.fromJson(observation.toJson());
      final reservationUpdates = resolveSubmittedReservations(
        tracked: tracked,
        reservations: reservations,
        fills: fills,
        pending: pending,
        at: now,
      );
      if (reservationUpdates.isNotEmpty) {
        await observations.saveEvidence(observation);
      }
      for (final updated in reservationUpdates) {
        await trackedStore.updateOrder(updated);
      }
      tracked = await trackedStore.load();
      final snapshot = AccountSnapshot(
        environment: 'real',
        fetchedAt: now,
        balance: balance,
        pendingOrders: pending,
        filledOrders: fills,
      );
      for (final order in resolveUnknownOrders(
        trackedOrders: tracked,
        snapshot: snapshot,
        clock: () => now,
        staleAfter: Duration.zero,
      )) {
        await trackedStore.updateOrder(order);
      }
      tracked = await trackedStore.load();
      // No acknowledgement keys here: reviewing broker facts does not prove
      // the operational strategy cycle or cash basis has been repaired.
      final rawReport = reconcileOrders(
        tracked: tracked,
        fills: fills,
        pending: pending,
        asOf: now,
      );
      await observations.save(observation, reviewFindings: rawReport.findings);
      reviewHolds = await observations.reviewHolds();
    } catch (e) {
      appLogger.e('재시작 대사: 조회/저장 실패 (${e.runtimeType})');
      return _lastReport = ReconcileReport(
        asOf: now,
        findings: const [],
        queryFailed: true,
        failureReason: e is AppError
            ? e.message
            : '조회 응답 또는 로컬 기록을 검증하지 못했습니다.',
      );
    }

    final currentReport = reconcileOrders(
      tracked: tracked,
      fills: fills,
      pending: pending,
      asOf: now,
      ackedKeys: acked,
    );
    final priorQty = {
      for (final fill in previous?.fills ?? const <FilledOrder>[])
        (fill.tradingDate, fill.orderNo, fill.symbol, fill.exchange, fill.side):
            double.parse(fill.filledQty),
    };
    final changed = fills
        .where(
          (fill) =>
              double.parse(fill.filledQty) >
              (priorQty[(
                    fill.tradingDate,
                    fill.orderNo,
                    fill.symbol,
                    fill.exchange,
                    fill.side,
                  )] ??
                  0),
        )
        .length;
    final report = ReconcileReport(
      asOf: now,
      changeSummary: (
        previousAt: previous?.observedAt,
        newOrIncreasedFills: changed,
        pending: pending.length,
      ),
      findings: [
        ...currentReport.findings,
        ...reviewHolds,
        for (final r in reservations)
          if (!const {
            ReservationMatchKind.observed,
            ReservationMatchKind.cancelledBeforeForwarding,
            ReservationMatchKind.actualOrderTerminated,
          }.contains(
            matchReservation(
              r,
              fills: fills,
              pending: pending,
              outcomes: reservationOutcomes,
            ).kind,
          ))
            ReconcileFinding(
              type: ReconcileDeltaType.reservationReview,
              symbol: r.symbol,
              detail:
                  '예약 ${r.receiptDate}/${r.receiptNo} → 실제 주문 ${r.actualOrderDate ?? '미확인'}/${r.actualOrderNo ?? '미전달'} · 상태 ${r.statusCode}. 전달·체결 연결을 확인하세요.',
            ),
      ],
    );

    if (report.requiresHalt) {
      try {
        await halt.trip('재시작 대사 이상 — ${report.summaryLine}');
      } catch (e) {
        appLogger.e('재시작 대사: HALT 트립 실패 (${e.runtimeType})');
      }
    }

    // 표면화 완료 처리 — 결과불명 주문에는 감사 기록에 판정 노트를 남기고,
    // 브로커 항목의 ack는 사용자가 직접 검토한 뒤에만 저장한다.
    try {
      for (final finding in report.byType(
        ReconcileDeltaType.midOrderAmbiguous,
      )) {
        final id = finding.trackedOrderId;
        if (id == null) continue;
        final order = tracked.where((o) => o.id == id).firstOrNull;
        if (order == null ||
            order.history.any(
              (h) => h.note?.contains(reconcileVerdictMarker) ?? false,
            )) {
          continue;
        }
        await trackedStore.updateOrder(
          order.annotate('$reconcileVerdictMarker ${finding.detail}', now),
        );
      }
    } catch (e) {
      appLogger.e('재시작 대사: 표면화 기록 실패 (${e.runtimeType})');
    }

    _lastRunAt = now;
    return _lastReport = report;
  }
}
