import 'broker_verification_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/broker_provider.dart';
import '../../providers/orders_provider.dart';
import '../../domain/orders/order_reconciliation.dart';
import '../../domain/orders/broker_reservation.dart';
import '../widgets/section_card.dart';

/// Last durable broker facts and a read-only recovery action. No simulated P&L
/// or automatic lot assignment is presented as account truth.
class BrokerObservationCard extends ConsumerStatefulWidget {
  const BrokerObservationCard({super.key});
  @override
  ConsumerState<BrokerObservationCard> createState() =>
      _BrokerObservationCardState();
}

class _BrokerObservationCardState extends ConsumerState<BrokerObservationCard> {
  bool _loading = false;
  String? _message;
  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _message = null;
    });
    final service = ref.read(orderReconciliationServiceProvider);
    try {
      final repo = await ref.read(activeBrokerRepositoryProvider.future);
      if (repo == null) throw StateError('연결된 계좌가 없습니다.');
      if (!mounted ||
          !identical(service, ref.read(orderReconciliationServiceProvider))) {
        return;
      }
      final report = await service.run(repo, force: true);
      if (!mounted ||
          !identical(service, ref.read(orderReconciliationServiceProvider))) {
        return;
      }
      ref.read(lastReconcileReportProvider.notifier).state = report;
      ref.invalidate(brokerObservationProvider);
      ref.invalidate(trackedOrdersProvider);
      ref.invalidate(haltTrippedProvider);
      _message = report == null
          ? '실계좌 연결 후 대사할 수 있습니다.'
          : report.queryFailed
          ? report.failureReason ?? '계좌 대사에 실패했습니다.'
          : '브로커 내역을 저장했습니다. ${report.summaryLine}';
    } catch (_) {
      if (mounted) _message = '계좌 대사를 완료하지 못했습니다. 연결과 저장 상태를 확인하세요.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _review() async {
    final service = ref.read(orderReconciliationServiceProvider);
    final report = ref.read(lastReconcileReportProvider);
    if (report == null) return;
    final findings = report.findings.where((f) => f.ackKey != null).toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('브로커 내역 확인'),
        content: SizedBox(
          width: 420,
          height: 360,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '브로커 내역과 아래 항목을 직접 대조한 경우에만 확인하세요. 이 확인은 전략 회차 배정, 결과불명 주문 해소 또는 HALT 해제를 하지 않습니다.',
                ),
                for (final f in findings)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(f.detail),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('돌아가기'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('내역을 대조했습니다'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        !identical(service, ref.read(orderReconciliationServiceProvider))) {
      return;
    }
    try {
      await service.acknowledgeFindings(report);
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _message = '확인 기록을 저장하지 못했습니다. 다시 대사하세요.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final observation = ref.watch(brokerObservationProvider);
    final report = ref.watch(lastReconcileReportProvider);
    return SectionCard(
      title: '실제 계좌 대사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          observation.when(
            loading: () => const Text('저장된 계좌 내역을 읽는 중입니다.'),
            error: (e, s) =>
                const Text('저장된 계좌 내역을 읽지 못했습니다. 신규 매수 전 재확인이 필요합니다.'),
            data: (value) {
              if (value == null) {
                return const Text('저장된 대사 내역이 없습니다. 신규 매수 전에 계좌를 조회합니다.');
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '조회 기간 ${value.fromDate} ~ ${value.toDate} · ${value.observedAt.toLocal()}',
                  ),
                  Text(
                    'USD 예수금 ${value.balance.cashUsd.toStringAsFixed(2)} · 보유 ${value.balance.positions.length}종목',
                  ),
                  Text(
                    '체결 ${value.fills.length}건 · 미체결 ${value.pending.length}건',
                  ),
                  if (value.reservationsChecked)
                    Text(
                      'KIS 예약 ${value.reservations.length}건 · 접수번호와 실제 주문번호를 별도로 대조합니다.',
                    ),
                  for (final r in value.reservations.take(10))
                    Text(
                      '예약 ${r.receiptDate}/${r.receiptNo} · ${r.symbol} ${r.side == 'buy' ? '매수' : '매도'} ${r.qty}주'
                      '\n→ 실제 주문 ${r.actualOrderDate ?? '미확인'}/${r.actualOrderNo ?? '미전달'} · '
                      '${matchReservation(r, fills: value.fills, pending: value.pending, outcomes: value.reservationOutcomes).kind == ReservationMatchKind.observed
                          ? '조회 대조됨 (원장 배정·종료 확정 아님)'
                          : r.cancelledBeforeForwarding
                          ? '전달 전 취소 확인'
                          : matchReservation(r, fills: value.fills, pending: value.pending, outcomes: value.reservationOutcomes).kind == ReservationMatchKind.actualOrderTerminated
                          ? '실제 주문 무체결 종료 확인'
                          : '연결 확인 대기'}'
                      '\n증권사 상태 ${r.statusCode} ${r.statusName}',
                    ),
                  for (final fill in value.fills.take(5))
                    Text(
                      '${fill.tradingDate} ${fill.symbol} ${fill.side == 'buy' ? '매수' : '매도'} ${fill.filledQty}/${fill.ordQty}주 @${fill.filledPrice}',
                    ),
                  const Text(
                    '브로커 조회 당시의 누적 체결입니다. 동파 회차·수수료·세금·현금 정산은 아직 자동 배정되지 않습니다.',
                  ),
                ],
              );
            },
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const BrokerVerificationPage(),
              ),
            ),
            child: const Text('주문 없는 조회 검증 · 운용 로그'),
          ),
          if (_message != null) Text(_message!),
          if (report?.byType(ReconcileDeltaType.operationalReview).isNotEmpty ??
              false)
            const Text(
              '회차·잔액 검토 이력이 있습니다. 확인되지 않은 상태의 신규 매수는 중단됩니다. SOXL은 주문 화면의 실제 회차·잔액 확인에서 대조하세요. 다른 전략의 보류와 HALT는 별도로 유지됩니다.',
            ),
          if (report != null &&
              !report.queryFailed &&
              report.findings.any((f) => f.ackKey != null))
            OutlinedButton(
              onPressed: _loading ? null : _review,
              child: const Text('미확인 브로커 내역 검토'),
            ),
          OutlinedButton(
            key: const ValueKey('reconcile-account-now'),
            onPressed: _loading ? null : _refresh,
            child: Text(_loading ? '계좌 대사 중…' : '계좌 다시 대사'),
          ),
        ],
      ),
    );
  }
}
