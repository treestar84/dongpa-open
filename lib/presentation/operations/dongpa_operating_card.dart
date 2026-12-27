import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../data/dongpa/dongpa_operating_store.dart';
import '../../data/operations/operation_audit_store.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/orders/order_reconciliation.dart' show reconcileKeyForFill;
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_operating_provider.dart';
import '../../providers/regime_provider.dart';
import '../../providers/orders_provider.dart';
import '../../providers/dongpa_close_provider.dart';
import '../../providers/dongpa_automation_provider.dart';
import '../../domain/dongpa/dongpa_holding_adjustment.dart';
import 'statement_adjustment_dialog.dart';
import '../widgets/section_card.dart';
import '../widgets/order_review_action.dart';
import '../widgets/money_text.dart';
import '../../domain/broker/broker_types.dart';
import 'usd_movement_dialog.dart';

class DongpaOperatingCard extends ConsumerStatefulWidget {
  const DongpaOperatingCard({super.key});
  @override
  ConsumerState<DongpaOperatingCard> createState() =>
      _DongpaOperatingCardState();
}

class _DongpaOperatingCardState extends ConsumerState<DongpaOperatingCard> {
  bool _busy = false;
  bool _recovering = false;
  String? _message;
  void _refreshViews() {
    ref.invalidate(dongpaOperatingCheckpointProvider);
    ref.invalidate(dongpaOperatingPlanProvider);
    ref.invalidate(dongpaPendingArchivedPlanProvider);
    ref.invalidate(brokerObservationProvider);
    ref.invalidate(trackedOrdersProvider);
    ref.invalidate(haltTrippedProvider);
  }

  Future<void> _recoverMissedDays() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final store = ref.read(dongpaOperatingStoreProvider);
    final audit = ref.read(operationAuditStoreProvider);
    try {
      final point = await store.latest();
      if (point == null) throw const BusinessError('실제 회차·잔액을 먼저 확인하세요.');
      final through = dateCompact(
        lastCompletedOperatingDay(ref.read(orderClockProvider)()),
      );
      if (!mounted ||
          !identical(store, ref.read(dongpaOperatingStoreProvider))) {
        return;
      }
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('미접속일 무거래 복구 확인'),
          content: Text(
            '원장 기준일 ${point.state.asOf} 이후 미국 거래일 $through까지 주문을 제출하지 않았고, 증권사 예약·주문·체결 내역에도 거래가 없음을 직접 확인했습니까?\n\n최대 20 거래일을 하루씩 대조·정산합니다. 기존 회차와 매도 누락을 보존하며 손절일이 지난 회차는 다음 계획에서 MOC로 제안합니다. 과거 주문·추가 매수·새 승인은 생성하지 않습니다. 중간 오류가 나면 이미 확정된 날짜는 보존하고 나머지만 중단합니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('돌아가기'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('무거래 내역 확인·복구'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      final recover = ref.read(dongpaMissedDayRecoveryProvider);
      setState(() => _recovering = true);
      final count = await auditedOperation(
        audit,
        OperationStage.missedDayRecovery,
        () => recover(
          checkpointId: point.id,
          throughDate: through,
          periodReviewed: true,
          active: () =>
              mounted &&
              identical(store, ref.read(dongpaOperatingStoreProvider)),
        ),
        count: (n) => n,
      );
      _message =
          '$count 거래일의 미매수·매도 미제출을 실제 원장에 기록했습니다. 다음 거래일 계획을 확인하고 다시 승인하세요.';
    } catch (e) {
      _message = e is AppError
          ? e.message
          : '누락일 복구가 중단되었습니다. 확정된 날짜와 운용 로그를 확인하세요.';
    } finally {
      if (mounted) {
        _recovering = false;
        _refreshViews();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _cashMovements() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final store = ref.read(dongpaOperatingStoreProvider);
    final service = ref.read(orderReconciliationServiceProvider);
    final audit = ref.read(operationAuditStoreProvider);
    try {
      final repo = await ref.read(activeBrokerRepositoryProvider.future);
      if (repo == null || repo.isMock) {
        throw const BusinessError('실계좌 조회 연결이 필요합니다.');
      }
      final report = await service.run(repo, force: true);
      if (report == null || report.queryFailed) {
        throw const BusinessError('전체 계좌 조회를 완료하지 못했습니다.');
      }
      if (!mounted ||
          !identical(store, ref.read(dongpaOperatingStoreProvider))) {
        return;
      }
      final review = await store.usdMovementReview();
      if (!mounted ||
          !identical(store, ref.read(dongpaOperatingStoreProvider))) {
        return;
      }
      final result = await showDialog<UsdMovementAttestation>(
        context: context,
        builder: (_) => UsdMovementDialog(
          fromAt: review.fromAt,
          throughAt: review.basis.observation.observedAt,
          cashUsd: review.basis.observation.balance.cashUsd,
          recorded: review.recorded,
        ),
      );
      if (result == null || !mounted) return;
      if (!identical(store, ref.read(dongpaOperatingStoreProvider))) {
        throw const BusinessError('계좌가 바뀌었습니다.');
      }
      await auditedOperation(
        audit,
        OperationStage.cashMovement,
        () => store.recordUsdMovements(
          expectedCheckpointId: review.checkpointId,
          expectedObservationDigest: review.basis.digest,
          movements: result.rows,
          statementReference: result.reference,
          completePeriodChecked: true,
        ),
        evidenceId: (id) => id,
      );
      _message =
          'USD 이동 명세를 보존했습니다. 원금 반환·체결·비용·잔액이 모두 맞을 때만 주문 재개·일말 확정이 가능합니다. RP 매도나 자동 승인은 수행하지 않았습니다.';
    } catch (e) {
      _message = e is AppError
          ? e.message
          : 'USD 명세를 저장하지 못했습니다. 금액·게시 시각과 현재 조회를 확인하세요.';
    } finally {
      if (mounted) {
        _refreshViews();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _notSubmitted(
    String checkpointId,
    String planId,
    String date,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final store = ref.read(dongpaOperatingStoreProvider);
    final service = ref.read(orderReconciliationServiceProvider);
    final audit = ref.read(operationAuditStoreProvider);
    try {
      if (!mounted) return;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('실제 매수 미제출 확인'),
          content: Text(
            '미국 거래일 $date의 SOXL 매수 주문을 보내지 않았고, 증권사 주문·체결 내역에서도 매수가 없음을 확인했습니까?\n\n기존 회차·매도·손익은 보존합니다. 저장 뒤 같은 날 매수는 차단되며, 장 마감 후 전체 조회·비용·잔액이 맞아야 실제 일말이 확정됩니다. 주문 취소나 시뮬레이션 수정이 아닙니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('돌아가기'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('증권사 내역 확인·미매수 기록'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      if (!identical(store, ref.read(dongpaOperatingStoreProvider))) {
        throw const BusinessError('계좌가 바뀌었습니다.');
      }
      final repo = await ref.read(activeBrokerRepositoryProvider.future);
      if (repo == null || repo.isMock) {
        throw const BusinessError('실계좌 조회 연결이 필요합니다.');
      }
      final report = await service.run(repo, force: true);
      if (!mounted ||
          !identical(store, ref.read(dongpaOperatingStoreProvider))) {
        throw const BusinessError('조회 중 계좌가 바뀌었습니다.');
      }
      if (report == null || report.queryFailed) {
        throw const BusinessError('전체 주문·체결 조회를 완료하지 못했습니다.');
      }
      await auditedOperation(
        audit,
        OperationStage.lineDisposition,
        () => store.confirmBuyNotSubmitted(
          expectedCheckpointId: checkpointId,
          expectedPlanId: planId,
          brokerHistoryChecked: true,
        ),
        date: date,
        evidenceId: (id) => id,
      );
      _message =
          '실제 미매수 확인을 보존했습니다. 일말 조회·정산으로 장부를 이어가세요. 다음 날 누락분을 추가 매수하지 않습니다.';
    } catch (e) {
      _message = e is AppError
          ? e.message
          : '미매수 확인을 저장하지 못했습니다. 실제 주문·회차를 확인하세요.';
    } finally {
      if (mounted) {
        _refreshViews();
        setState(() => _busy = false);
      }
    }
  }

  void _stopForReview() {
    ref.read(dongpaRecoveryStopEpochProvider.notifier).state++;
    if (ref.exists(dongpaAutomationProvider)) {
      ref.read(dongpaAutomationProvider.notifier).stop();
    }
    if (ref.exists(dongpaCloseControllerProvider)) {
      ref.read(dongpaCloseControllerProvider.notifier).stop();
    }
  }

  Future<void> _review() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final store = ref.read(dongpaOperatingStoreProvider);
    final service = ref.read(orderReconciliationServiceProvider);
    try {
      final repo = await ref.read(activeBrokerRepositoryProvider.future);
      if (repo == null || repo.isMock) {
        throw const BusinessError('실계좌 연결 후 실제 원장을 확인할 수 있습니다.');
      }
      Future<DongpaOperatingReviewBasis> freshBasis() async {
        if (!mounted ||
            !identical(store, ref.read(dongpaOperatingStoreProvider))) {
          throw const BusinessError('선택 계좌가 바뀌었습니다.');
        }
        final report = await service.run(repo, force: true);
        if (!mounted ||
            !identical(store, ref.read(dongpaOperatingStoreProvider))) {
          throw const BusinessError('선택 계좌가 바뀌었습니다.');
        }
        ref.read(lastReconcileReportProvider.notifier).state = report;
        if (report == null || report.queryFailed) {
          throw const BusinessError('계좌 대사를 완료하지 못했습니다.');
        }
        return store.reviewBasis();
      }

      if (!mounted ||
          !identical(store, ref.read(dongpaOperatingStoreProvider))) {
        return;
      }
      final running =
          (ref.exists(dongpaAutomationProvider) &&
              ref.read(dongpaAutomationProvider).running) ||
          (ref.exists(dongpaCloseControllerProvider) &&
              ref.read(dongpaCloseControllerProvider).running);
      if (running) {
        final stop = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('자동 운용을 중지하고 원장을 조정할까요?'),
            content: const Text(
              '조정하는 동안 자동 주문과 자동 정산을 중지합니다. 접수된 주문과 보유분은 유지됩니다.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('계속 운용'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('중지하고 조정'),
              ),
            ],
          ),
        );
        if (!mounted ||
            stop != true ||
            !identical(store, ref.read(dongpaOperatingStoreProvider))) {
          return;
        }
      }
      _stopForReview();
      final basis = await freshBasis();
      final config = await ref.read(dongpaEffectiveConfigProvider.future);
      if (!mounted ||
          !identical(store, ref.read(dongpaOperatingStoreProvider))) {
        return;
      }
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _OperatingReviewDialog(
          basis: basis,
          previous: basis.checkpoint?.state,
          config: config,
          now: store.clock(),
          refresh: freshBasis,
          accountLabel:
              '${repo.brokerId.name.toUpperCase()} · 계좌 끝 ${repo.accountNo.length > 4 ? repo.accountNo.substring(repo.accountNo.length - 4) : repo.accountNo}',
          save: (basis, state, costs, terminal) async {
            if (!mounted ||
                !identical(store, ref.read(dongpaOperatingStoreProvider))) {
              throw const BusinessError('선택 계좌가 바뀌었습니다.');
            }
            final currentConfig = await ref.read(
              dongpaEffectiveConfigProvider.future,
            );
            if (operatingDigest(currentConfig.toJson()) !=
                operatingDigest(config.toJson())) {
              throw const BusinessError('설정이 변경되었습니다. 확인 화면을 다시 여세요.');
            }
            if (!mounted ||
                !identical(store, ref.read(dongpaOperatingStoreProvider))) {
              throw const BusinessError('선택 계좌가 바뀌었습니다.');
            }
            await store.confirm(
              basis: basis,
              state: state,
              config: config,
              costsAndAllocationConfirmed: costs,
              terminalOrdersConfirmed: terminal,
            );
          },
        ),
      );
      if (saved == true && mounted) {
        _message =
            '실제 회차·잔액을 저장했습니다. 다음 거래일 주문표를 확인하세요. HALT 해제와 주문 승인은 별도로 진행하세요.';
      }
    } catch (e) {
      if (mounted) {
        _message = e is AppError
            ? e.message
            : '확인 원장을 저장하지 못했습니다. 입력과 연결을 확인하세요.';
      }
    } finally {
      if (mounted) {
        _refreshViews();
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _submit(
    DongpaOperatingPlanView plan,
    DongpaOperatingLine line,
  ) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final repo = await ref.read(
        orderSubmissionRepositoryProvider('dongpa_soxl').future,
      );
      if (repo == null || repo.isMock) {
        throw const BusinessError('실제 원장의 주문은 실전 운용 계좌에서만 승인할 수 있습니다.');
      }
      if (!mounted) return;
      final side = line.side == 'buy' ? '매수' : '매도';
      final amount = line.method == 'MOC'
          ? '종가 시장가 · 체결 금액 미정'
          : '${formatUsd(line.price)} × ${line.qty}주\n주문 금액 ${formatUsd(line.price * line.qty)} · 비용 제외';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('실제 원장 주문 승인'),
          content: Text(
            '실전 · ${repo.brokerId.shortName} ${repo.orderAccountLabel}\n'
            '미국 거래일 ${plan.tradingDate} · AMEX\n'
            'SOXL $side ${line.qty}주 · ${line.method}\n$amount\n\n'
            '이 주문 한 건을 증권사에 전송합니다. 접수 후 체결 여부는 별도로 확인하세요.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('돌아가기'),
            ),
            OrderReviewAction(label: '실전 $side 제출', gateway: repo),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (!identical(
            repo,
            ref
                .read(orderSubmissionRepositoryProvider('dongpa_soxl'))
                .asData
                ?.value,
          ) ||
          !identical(
            plan,
            ref.read(dongpaOperatingPlanProvider).asData?.value,
          )) {
        throw const BusinessError('계좌 또는 원장 주문표가 변경되었습니다. 다시 확인하세요.');
      }
      final result = await submitManuallyApprovedOrder(
        repo,
        symbol: 'SOXL',
        exchange: 'AMEX',
        side: line.side,
        qty: '${line.qty}',
        price: '${line.price}',
        method: line.method,
        operatingCheckpointId: plan.checkpoint.id,
        operatingLineId: line.id,
        approvedAt: ref.read(orderClockProvider)(),
        verifySession: captureManualSession(ref),
      );
      if (mounted) {
        _message = '주문 접수 ${result.orderNo}. 체결 완료를 뜻하지 않습니다. 계좌 대사로 확인하세요.';
      }
    } catch (e) {
      if (mounted) {
        _message = e is AppError
            ? e.message
            : '주문 결과를 확인하지 못했습니다. 재주문하지 말고 계좌를 대사하세요.';
      }
    } finally {
      if (mounted) {
        _refreshViews();
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final checkpoint = ref.watch(dongpaOperatingCheckpointProvider);
    final plan = ref.watch(dongpaOperatingPlanProvider);
    final pending = ref.watch(dongpaPendingArchivedPlanProvider);
    return SectionCard(
      title: '실제 회차·잔액 (SOXL)',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '계획과 다르게 샀거나 팔았다면 실제 회차·잔액 확인에서 증권사 명세에 맞춰 보유 수량·잔여 원가·동파 현금을 조정하세요.',
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _review,
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(_busy ? '확인 중…' : '실제 회차·잔액 확인'),
          ),
          OutlinedButton(
            key: const ValueKey('recover-unsubmitted-days'),
            onPressed: _busy ? null : _recoverMissedDays,
            child: const Text('미접속일 무거래 확인·복구'),
          ),
          if (_recovering)
            TextButton(
              onPressed: () =>
                  ref.read(dongpaRecoveryStopEpochProvider.notifier).state++,
              child: const Text('누락일 복구 중지'),
            ),
          const ExpansionTile(
            key: PageStorageKey('dongpa-operating-recovery-help'),
            tilePadding: EdgeInsets.zero,
            title: Text('불일치·원복 후 재개 방법', style: TextStyle(fontSize: 13)),
            children: [
              Text(
                '원복·설정 초기화는 이미 이루어진 실제 거래를 취소하지 않습니다. 예상 수량과 맞추기 위한 추가 매매도 하지 않습니다.\n'
                '1. 자동 주문을 중지하고 증권사 체결·미체결·실제 비용을 확인하세요.\n'
                '2. RP를 매도했다면 USD 예수금과 주문 가능 금액을 확인하세요.\n'
                '3. 실제 회차·잔액 확인을 열고 남은 각 매수일의 수량·원가·목표가·손절일과 동파 배정 현금을 입력하세요. 동파 외 SOXL은 이 전략이 매도할 대상이 아닙니다.\n'
                '4. 확인 원장 저장 후 다음 거래일 주문표를 확인하고, 필요한 HALT 해제와 자동 주문 기간·한도를 다시 승인하세요.\n'
                '거래가 끝나지 않았거나 근거가 부족하면 신규 매수를 계속 중단합니다. 저장은 주문 전송·자동 승인·HALT 해제를 하지 않습니다.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
          checkpoint.when(
            loading: () => const Text('확인 원장 조회 중…'),
            error: (e, s) => const Text('확인 원장을 읽지 못했습니다.'),
            data: (value) => Text(
              value == null
                  ? '아직 확인한 실제 원장이 없습니다.'
                  : '기준일 ${value.state.asOf} · ${value.state.lots.length}회차 / ${value.state.holdingQty}주\n동파 현금 \$${value.state.cash.toStringAsFixed(2)} · 운용자본 \$${value.state.capital.toStringAsFixed(2)}',
            ),
          ),
          if ((checkpoint.isLoading ? null : checkpoint.asData?.value)
              case final saved?)
            ExpansionTile(
              key: PageStorageKey('dongpa-checkpoint-evidence-${saved.id}'),
              title: const Text('최근 원장 확인 근거'),
              children: [
                ListTile(title: Text(saved.state.note)),
                for (final lot in saved.state.lots)
                  ListTile(
                    title: Text(
                      '${displayTradingDate(lot.buyDate)} · ${lot.qty}주 · 잔여원가 USD ${lot.costBasis}',
                    ),
                    subtitle: Text(lot.evidence),
                  ),
              ],
            ),
          plan.when(
            loading: () => const Text('실제 주문표 확인 중…'),
            error: (e, s) =>
                Text(e is AppError ? e.message : '실제 주문표를 확인하지 못했습니다.'),
            data: (value) => value == null
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('다음 거래일 ${value.tradingDate} · 각 주문을 별도 승인'),
                      for (final line in value.lines)
                        OutlinedButton(
                          onPressed:
                              _busy ||
                                  (pending.asData?.value?.unsubmittedLineIds
                                          .contains(line.id) ??
                                      false)
                              ? null
                              : () => _submit(value, line),
                          child: Text(
                            'SOXL ${line.side == 'buy' ? '매수' : '매도'} ${line.qty}주 · ${line.method} ${line.method == 'MOC' ? '' : '\$${line.price.toStringAsFixed(2)}'}',
                          ),
                        ),
                      if (value.lines.isEmpty) const Text('제출할 주문이 없습니다.'),
                    ],
                  ),
          ),
          pending.when(
            loading: () => const SizedBox.shrink(),
            error: (e, s) => const Text('보존 계획 조회 실패 · 실제 미매수 확인을 진행할 수 없습니다.'),
            data: (value) =>
                value == null ||
                    !(value.plan['lines'] as List).any(
                      (l) => l['side'] == 'buy',
                    )
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('보존된 계획: 미국 거래일 ${value.plan['date']}'),
                      if (value.dispositionSource != null)
                        Text(
                          value.dispositionSource == 'userConfirmedNotSubmitted'
                              ? '사용자 실제 미매수 확인됨 · 일말 대사 대기'
                              : 'KIS 매도 우선 미집행 기록됨 · 일말 대사 대기',
                        )
                      else
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _notSubmitted(
                                  value.checkpointId,
                                  value.id,
                                  value.plan['date'] as String,
                                ),
                          child: const Text('이 거래일의 실제 미매수 확인'),
                        ),
                    ],
                  ),
          ),
          if (_message != null) Text(_message!),
          if (checkpoint.asData?.value != null)
            OutlinedButton(
              onPressed: _busy ? null : _cashMovements,
              child: const Text('USD RP·입출금 명세 확인'),
            ),
        ],
      ),
    );
  }
}

class _OperatingReviewDialog extends StatefulWidget {
  const _OperatingReviewDialog({
    required this.accountLabel,
    required this.basis,
    required this.previous,
    required this.config,
    required this.now,
    required this.refresh,
    required this.save,
  });
  final String accountLabel;
  final DongpaOperatingReviewBasis basis;
  final DongpaOperatingState? previous;
  final DongpaConfig config;
  final DateTime now;
  final Future<DongpaOperatingReviewBasis> Function() refresh;
  final Future<void> Function(
    DongpaOperatingReviewBasis,
    DongpaOperatingState,
    bool,
    bool,
  )
  save;
  @override
  State<_OperatingReviewDialog> createState() => _OperatingReviewDialogState();
}

class _OperatingReviewDialogState extends State<_OperatingReviewDialog> {
  late DongpaOperatingReviewBasis basis = widget.basis;
  late final fields = <String, TextEditingController>{
    '기준 거래일 (YYYYMMDD)': TextEditingController(
      text: dateCompact(lastCompletedOperatingDay(widget.now)),
    ),
    '현재 운용자본 (USD)': TextEditingController(
      text: Decimal.parse(
        (widget.previous?.capital ?? widget.config.initialCapital).toString(),
      ).toString(),
    ),
    '동파 배정 현금 (USD)': TextEditingController(
      text: widget.previous == null
          ? ''
          : Decimal.parse(widget.previous!.cash.toString()).toString(),
    ),
    '완료 거래일 수': TextEditingController(
      text: widget.previous?.completedDays.toString() ?? '',
    ),
    '시즌': TextEditingController(text: '${widget.previous?.season ?? 1}'),
    '동파 외 SOXL 수량': TextEditingController(
      text:
          widget.previous?.outsideQty.toString() ??
          (widget.basis.observation.balance.positions.any(
                (p) =>
                    p.symbol == 'SOXL' &&
                    Decimal.tryParse(p.qty) != Decimal.zero,
              )
              ? ''
              : '0'),
    ),
    '잔액·회차 확인 근거': TextEditingController(),
  };
  late final lots = <Map<String, TextEditingController>>[
    for (final l in widget.previous?.lots ?? <DongpaOperatingLot>[]) _lot(l),
  ];
  bool costs = false, terminal = false, busy = false;
  String? error;
  String? _cashEvidence;
  bool _refreshFailed = false;
  final _closedEvidence = <String>[];
  final _adjustedLots = <Map<String, TextEditingController>>{};
  Map<String, TextEditingController> _lot([DongpaOperatingLot? l]) => {
    '매수일 (YYYYMMDD)': TextEditingController(text: l?.buyDate),
    '남은 수량': TextEditingController(text: l?.qty.toString()),
    '잔여 취득원가 (비용 포함 USD)': TextEditingController(text: l?.costBasis.toString()),
    '확정 목표가 (USD)': TextEditingController(text: l?.targetPrice.toString()),
    '손절 예정일 (YYYYMMDD)': TextEditingController(text: l?.stopDate),
    '회차 확인 근거': TextEditingController(text: l?.evidence),
  };
  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    for (final l in lots) {
      for (final c in l.values) {
        c.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final v = fields.values.map((c) => c.text.trim()).toList();
      final state = DongpaOperatingState(
        asOf: v[0],
        capital: reviewedOperatingUsd(v[1]),
        cash: reviewedOperatingUsd(v[2]),
        completedDays: int.parse(v[3]),
        season: int.parse(v[4]),
        outsideQty: int.parse(v[5]),
        note: {
          if (v[6].isNotEmpty) v[6],
          ?_cashEvidence,
          ..._closedEvidence,
          if (v[6].isEmpty && _cashEvidence == null && _closedEvidence.isEmpty)
            for (final lot in _adjustedLots) lot['회차 확인 근거']!.text.trim(),
        }.join('\n'),
        lots: [for (final l in lots) _readLot(l)],
      );
      await widget.save(basis, state, costs, terminal);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              error = e is AppError ? e.message : '날짜·수량·금액·확인 근거를 빠짐없이 입력하세요.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  DongpaOperatingLot _readLot(Map<String, TextEditingController> l) {
    final v = l.values.map((c) => c.text.trim()).toList();
    return DongpaOperatingLot(
      id:
          widget.previous?.lots
              .where((lot) => lot.buyDate == v[0])
              .firstOrNull
              ?.id ??
          'lot-${v[0]}',
      buyDate: v[0],
      qty: int.parse(v[1]),
      costBasis: reviewedOperatingUsd(v[2]),
      targetPrice: reviewedOperatingUsd(v[3]),
      stopDate: v[4],
      evidence: v[5],
    );
  }

  Future<void> _refresh() async {
    setState(() {
      busy = true;
      _edited();
    });
    try {
      final value = await widget.refresh();
      if (value.scope != basis.scope ||
          value.checkpoint?.id != basis.checkpoint?.id) {
        throw const BusinessError(
          '조정 중 원장 기준이 바뀌었습니다. 이 창을 닫고 최신 원장에서 다시 시작하세요.',
        );
      }
      if (mounted) {
        setState(() {
          final old = basis.observation.balance;
          final latest = value.observation.balance;
          final cashChanged =
              latest.cashUsd != old.cashUsd ||
              latest.cashUsdVerified != old.cashUsdVerified;
          String holdingEvidence(DongpaOperatingReviewBasis review) =>
              operatingDigest([
                operatingAccountDigest(review.observation, cashUsd: 0),
                review.observation.fills
                    .where((f) => f.symbol == 'SOXL' && f.exchange == 'AMEX')
                    .map(reconcileKeyForFill)
                    .toList()
                  ..sort(),
              ]);
          final holdingsChanged =
              holdingEvidence(value) != holdingEvidence(basis);
          if (cashChanged && _cashEvidence != null) {
            fields['동파 배정 현금 (USD)']!.clear();
            _cashEvidence = null;
          }
          if (holdingsChanged) {
            for (final lot in _adjustedLots) {
              lot['회차 확인 근거']!.clear();
            }
            _adjustedLots.clear();
          }
          if (cashChanged || holdingsChanged) {
            error = '최근 조회에서 현금·보유분 또는 체결 명세가 바뀌었습니다. 입력한 수량·원가·현금을 다시 대조하세요.';
          }
          _refreshFailed = false;
          basis = value;
          costs = false;
          terminal = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _refreshFailed = true;
          error = e is AppError ? e.message : '계좌를 다시 조회하지 못했습니다.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _edited() {
    costs = false;
    terminal = false;
    error = null;
  }

  void _removeLot(int index) {
    final removed = lots.removeAt(index);
    _adjustedLots.remove(removed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final field in removed.values) {
        field.dispose();
      }
    });
  }

  Future<void> _adjust({int? index}) async {
    final balance = basis.observation.balance;
    int? remaining;
    final String comparison;
    try {
      if (index == null) {
        if (!balance.cashUsdVerified) {
          throw const BusinessError('확인된 USD 예수금이 필요합니다.');
        }
        comparison =
            '증권사 예수금 USD ${balance.cashUsd} · 현재 입력한 동파 현금 USD ${fields["동파 배정 현금 (USD)"]!.text}';
      } else {
        final actual = confirmedSoxlShares(balance);
        final outside = int.tryParse(fields['동파 외 SOXL 수량']!.text.trim());
        if (outside == null || outside < 0) {
          throw const BusinessError('동파 외 보유 수량을 먼저 확인하세요.');
        }
        var other = BigInt.zero;
        for (final (i, lot) in lots.indexed) {
          if (i == index) continue;
          final qty = int.tryParse(lot['남은 수량']!.text.trim());
          if (qty == null || qty <= 0) {
            throw const BusinessError('다른 회차의 남은 수량을 먼저 입력하세요.');
          }
          other += BigInt.from(qty);
        }
        final available = BigInt.from(actual) - BigInt.from(outside) - other;
        if (available.isNegative) {
          throw const BusinessError(
            '다른 회차와 동파 외 주식이 실제 보유보다 많습니다. 해당 수량을 먼저 대조하세요.',
          );
        }
        remaining = available.toInt();
        final old = lots[index]['남은 수량']!.text;
        final oldCost = lots[index]['잔여 취득원가 (비용 포함 USD)']!.text;
        comparison =
            '증권사 $actual주 중 동파 외 $outside주, 다른 회차 $other주\n선택한 회차 ${old.isEmpty ? "미입력" : "$old주"} → $remaining주 · 기존 원가 USD ${oldCost.isEmpty ? "미입력" : oldCost}';
      }
    } on BusinessError catch (e) {
      setState(() => error = e.message);
      return;
    }
    final result = await showDialog<StatementAdjustment>(
      context: context,
      builder: (_) => StatementAdjustmentDialog(
        balance: balance,
        comparison: comparison,
        lotShares: remaining,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _edited();
      if (index == null) {
        fields['동파 배정 현금 (USD)']!.text = result.amount;
        _cashEvidence = result.evidence;
      } else if (remaining == 0) {
        final date = lots[index]['매수일 (YYYYMMDD)']!.text;
        _closedEvidence.add('회차 $date · ${result.evidence}');
        _removeLot(index);
      } else {
        final lot = lots[index];
        lot['남은 수량']!.text = remaining.toString();
        lot['잔여 취득원가 (비용 포함 USD)']!.text = result.amount;
        lot['회차 확인 근거']!.text = result.evidence;
        _adjustedLots.add(lot);
      }
    });
  }

  String? get _accountBlocker {
    final observation = basis.observation;
    if (_refreshFailed) return '계좌 다시 대사를 완료한 뒤 저장하세요.';
    if (!observation.balance.cashUsdVerified) {
      return 'USD 예수금 확인 후 원장을 저장할 수 있습니다.';
    }
    if (observation.pending.isNotEmpty) {
      return '미체결 ${observation.pending.length}건 · 잔여 주문 종료 후 계좌를 다시 대사하세요.';
    }
    final asOf = fields['기준 거래일 (YYYYMMDD)']!.text.trim();
    if (RegExp(r'^[0-9]{8}$').hasMatch(asOf) &&
        observation.fills.any(
          (f) => f.tradingDate != null && f.tradingDate!.compareTo(asOf) > 0,
        )) {
      return '기준일 이후의 체결이 있습니다. 해당 거래일 마감 후 계좌를 다시 대사하세요.';
    }
    try {
      requireResolvedOperatingReservations(observation);
    } on BusinessError catch (e) {
      return e.message;
    }
    return null;
  }

  Widget _balanceComparison() {
    final observation = basis.observation;
    final outside = int.tryParse(fields['동파 외 SOXL 수량']!.text.trim());
    final quantities = lots.map((l) => int.tryParse(l['남은 수량']!.text.trim()));
    String summary;
    try {
      final actual = confirmedSoxlShares(observation.balance);
      if (outside == null ||
          outside < 0 ||
          quantities.any((q) => q == null || q < 0)) {
        summary = '증권사 SOXL $actual주 · 배정 수량 입력 필요';
      } else {
        final owned = quantities.cast<int>().fold<BigInt>(
          BigInt.zero,
          (sum, qty) => sum + BigInt.from(qty),
        );
        final delta = BigInt.from(actual) - owned - BigInt.from(outside);
        summary =
            '증권사 SOXL $actual주 · 입력한 동파 $owned주 + 동파 외 $outside주\n${delta == BigInt.zero
                ? "보유 수량 일치"
                : delta > BigInt.zero
                ? "아직 배정하지 않은 주식 $delta주"
                : "실제 보유량보다 ${delta.abs()}주 많이 배정"}';
      }
    } on BusinessError catch (e) {
      summary = e.message;
    }
    final fills =
        observation.fills
            .where((f) => f.symbol == 'SOXL' && f.exchange == 'AMEX')
            .toList()
          ..sort(
            (a, b) => '${b.tradingDate} ${b.orderTime}'.compareTo(
              '${a.tradingDate} ${a.orderTime}',
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(summary, style: Theme.of(context).textTheme.titleSmall),
        if (lots.length >= widget.config.seedSplit)
          Text(
            '보유 ${lots.length}회차 · 설정 ${widget.config.seedSplit}분할. 여유 회차가 생길 때까지 신규 매수 후보가 없습니다.',
          ),
        if (fills.isNotEmpty)
          ExpansionTile(
            key: const PageStorageKey('dongpa-review-recent-fills'),
            title: const Text('최근 증권사 SOXL 체결'),
            children: [
              for (final f in fills.take(5))
                ListTile(
                  title: Text(
                    '${f.tradingDate} · ${f.side == "buy" ? "매수" : "매도"} 누적 ${f.filledQty}주',
                  ),
                  subtitle: Text(
                    '평균 체결가 USD ${f.filledPrice} · 주문 ${f.orderNo}',
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _draftSummary() {
    final previous = widget.previous;
    if (previous == null) return const SizedBox.shrink();
    final values = lots.map(
      (lot) => Decimal.tryParse(lot['잔여 취득원가 (비용 포함 USD)']!.text.trim()),
    );
    final cost = values.every((value) => value != null && value > Decimal.zero)
        ? values
              .cast<Decimal>()
              .fold(Decimal.zero, (sum, value) => sum + value)
              .toString()
        : '입력 필요';
    final priorCost = previous.lots.fold(
      Decimal.zero,
      (sum, lot) => sum + Decimal.parse(lot.costBasis.toString()),
    );
    final cash = fields['동파 배정 현금 (USD)']!.text.trim();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        '기존 원장 → 조정 후\n배정 현금 USD ${previous.cash} → ${cash.isEmpty ? "입력 필요" : cash}\n잔여 취득원가 합계 USD $priorCost → $cost',
      ),
    );
  }

  Widget _field(
    MapEntry<String, TextEditingController> entry, {
    Map<String, TextEditingController>? lot,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      enabled: !busy,
      controller: entry.value,
      keyboardType: entry.key.contains('USD')
          ? const TextInputType.numberWithOptions(decimal: true)
          : entry.key.contains('근거')
          ? TextInputType.text
          : TextInputType.number,
      onChanged: (_) => setState(() {
        _edited();
        if (entry.key == '동파 배정 현금 (USD)') _cashEvidence = null;
        if (lot != null &&
            _adjustedLots.contains(lot) &&
            const {
              '남은 수량',
              '잔여 취득원가 (비용 포함 USD)',
              '매수일 (YYYYMMDD)',
            }.contains(entry.key)) {
          lot['회차 확인 근거']!.clear();
          _adjustedLots.remove(lot);
        }
      }),
      decoration: InputDecoration(
        labelText: entry.key,
        border: const OutlineInputBorder(),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('실제 회차·잔액 확인'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.accountLabel}\n조회 ${basis.observation.observedAt.toLocal()}\n계좌 USD 현금 ${basis.observation.balance.cashUsdVerified ? basis.observation.balance.cashUsd.toStringAsFixed(2) : '미확인 (RP 평가금액으로 대체하지 않음)'} · 미체결 ${basis.observation.pending.length}건',
            ),
            _balanceComparison(),
            const SizedBox(height: 12),
            for (final entry in fields.entries) ...[
              _field(entry),
              if (entry.key == '동파 외 SOXL 수량' && widget.previous == null)
                const Text('동파 외 수량을 확인하세요. 보유한 SOXL 전부가 동파 소유라면 0을 입력하세요.'),
              if (entry.key == '동파 배정 현금 (USD)')
                TextButton(
                  onPressed: busy || !basis.observation.balance.cashUsdVerified
                      ? null
                      : () => _adjust(),
                  child: const Text('실제 예수금으로 현금 조정'),
                ),
            ],
            for (var i = 0; i < lots.length; i++)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Text('보유 회차 ${i + 1}'),
                      for (final entry in lots[i].entries)
                        _field(entry, lot: lots[i]),
                      OutlinedButton(
                        onPressed: busy ? null : () => _adjust(index: i),
                        child: const Text('실제 보유로 회차 조정'),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                _edited();
                                _removeLot(i);
                              }),
                        child: const Text('이 회차 제거'),
                      ),
                    ],
                  ),
                ),
              ),
            OutlinedButton(
              onPressed:
                  busy || lots.length >= DongpaOperatingState.maxRecordedLots
                  ? null
                  : () => setState(() {
                      _edited();
                      lots.add(_lot());
                    }),
              child: const Text('보유 회차 추가'),
            ),
            const Text('같은 매수일의 추가 매수는 해당 회차에 합산하세요. 다른 매수일은 별도 회차로 입력하세요.'),
            _draftSummary(),
            if (_cashEvidence != null) Text(_cashEvidence!),
            for (final evidence in _closedEvidence) Text(evidence),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: costs,
              onChanged: busy
                  ? null
                  : (v) => setState(() => costs = v ?? false),
              title: const Text('실제 비용·동파 자본과 현금·다른 자산의 배정까지 대조했습니다.'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: terminal,
              onChanged: busy
                  ? null
                  : (v) => setState(() => terminal = v ?? false),
              title: const Text(
                '브로커에서 모든 잔여 주문이 종료된 것을 확인했습니다. 접수번호가 있는 동파 미종결 기록을 종료 처리하는 데 동의합니다.',
              ),
            ),
            const Text(
              '저장은 주문 전송이나 HALT 해제를 하지 않습니다. 새 체결·잔액 변동 시 다시 확인해야 합니다.',
            ),
            if ((int.tryParse(fields['완료 거래일 수']!.text.trim()) ?? 0) > 0)
              const Text(
                '운용 도중 수동으로 원장을 확정하면 다음 투자금 갱신일에는 실제 손익을 별도로 확인해야 합니다.',
              ),
            if (_accountBlocker case final reason?)
              Text(
                reason,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            TextButton(
              onPressed: busy ? null : _refresh,
              child: const Text('입력 유지하고 계좌 다시 대사'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context, false),
        child: const Text('돌아가기'),
      ),
      FilledButton(
        onPressed: busy || !costs || !terminal || _accountBlocker != null
            ? null
            : _save,
        child: const Text('확인 원장 저장'),
      ),
    ],
  );
}
