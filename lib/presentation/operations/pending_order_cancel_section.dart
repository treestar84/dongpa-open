/// 심볼 기준 미체결 주문 취소 섹션(2026-07-26, 전략 통제 요소 감사에서 발견한
/// 격차 보완). 동파(V1)만 `dongpa_live_order_section.dart`에 취소 흐름이
/// 있었고, 돌파·bond_sgov는 `submitOrder`만 있고 취소 경로가 아예 없었다.
///
/// **식별 정확도**: `PendingOrder`(계좌 실제 미체결)에는 전략 태그가 없다
/// (같은 심볼을 여러 전략이 매매할 수 있음 — 동파·돌파 둘 다 SOXL). [strategyId]
/// 를 주면 `strategyTrackedOrderNosProvider`(실경로 제출만 기록, 2026-07-27
/// 추가된 `TrackedOrder.strategyId` 기반)로 "이 전략이 낸 게 확인된" 주문을
/// 가려내 별도로 보여준다. 그 집합에 없는 나머지(다른 전략·수동 주문·mock/
/// paper라 애초에 기록이 없는 경우)는 "미확인"으로 분리하고
/// [ambiguousSymbolNote]로 경고한다 — 추정 매칭으로 얼버무리지 않는다
/// (fail-closed 원칙, 확인 다이얼로그에도 주문번호·수량·가격·시각 전부 표시).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/account/account_models.dart';
import '../../core/error.dart';
import '../../data/orders/cancellation_journal.dart';
import 'cancel_status_dialog.dart';
import '../../domain/broker/broker_types.dart';
import '../../providers/broker_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/account_pending_review_provider.dart';
import '../../providers/account_read_provider.dart';
import '../../core/broker_fields.dart';
import '../../domain/orders/pending_identity.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';

String _priceLabel(PendingOrder order) =>
    order.price > 0 && order.price.isFinite ? '\$${order.price}' : '단가 미확인';

class PendingOrderCancelSection extends ConsumerStatefulWidget {
  const PendingOrderCancelSection({
    super.key,
    required this.symbol,
    this.strategyId,
    this.ambiguousSymbolNote,
  }) : accountOrder = null;

  PendingOrderCancelSection.forAccount(PendingOrder order, {super.key})
    : accountOrder = order,
      symbol = order.symbol,
      strategyId = null,
      ambiguousSymbolNote = null;

  final PendingOrder? accountOrder;

  final String symbol;

  /// 주면 `strategyTrackedOrderNosProvider`로 이 전략이 낸 주문을 식별해
  /// "확인됨" 그룹으로 분리한다. 안 주면 전부 미확인으로 취급한다.
  final String? strategyId;

  /// 이 심볼을 다른 전략도 매매해 미체결이 섞일 수 있으면 경고 문구를 준다.
  final String? ambiguousSymbolNote;

  @override
  ConsumerState<PendingOrderCancelSection> createState() =>
      _PendingOrderCancelSectionState();
}

class _PendingOrderCancelSectionState
    extends ConsumerState<PendingOrderCancelSection> {
  String? _cancelingOrderNo;
  bool _sending = false;
  final _locked = <(BrokerAccountRepository, CancelOrderKey), String?>{};
  BrokerAccountRepository? _messageOrigin;
  CancelOrderKey? _lastOrder;
  String? _resultMessage;
  bool _resultOk = false;

  Future<bool> _confirm(
    PendingOrder order,
    BrokerAccountRepository origin, {
    required bool confirmed,
    required bool Function() valid,
    required bool accountRow,
  }) async {
    final sideLabel = order.side == 'buy' ? '매수' : '매도';
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => Consumer(
            builder: (context, dialogRef, _) {
              dialogRef.watch(activeBrokerRepositoryProvider);
              dialogRef.watch(accountSnapshotProvider);
              if (accountRow) {
                dialogRef.watch(accountPendingReviewProvider(order));
              }
              dialogRef.watch(
                sessionCancelAttemptProvider((origin, cancelOrderKey(order))),
              );
              if (!origin.isMock && order.tradingDate != null) {
                dialogRef.watch(cancelAttemptProvider(cancelOrderKey(order)));
              }
              if (!valid()) {
                return AlertDialog(
                  content: const Text('조회 또는 주문 기록이 바뀌었습니다. 미체결 내역을 다시 확인하세요.'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(false),
                      child: const Text('닫기'),
                    ),
                  ],
                );
              }
              return AlertDialog(
                title: const Text('미체결 주문 취소'),
                scrollable: true,
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${origin.brokerId.shortName} · ${origin.isMock ? '모의' : '실전'} · ${maskedBrokerAccount(origin.accountNo)}',
                    ),
                    Text('주문번호 ${order.orderNo}'),
                    Text('$sideLabel ${order.symbol}·${order.exchange}'),
                    Text('잔여 ${order.remainingQty}주 · ${_priceLabel(order)}'),
                    if (order.tradingDate != null)
                      Text('미국 거래일 ${order.tradingDate}'),
                    Text('접수 ${brokerClockLabel(order.orderTime) ?? "미확인"}'),
                    const SizedBox(height: 8),
                    const Text(
                      '제출 직전 잔량을 다시 조회합니다. 그 뒤에도 체결될 수 있으니 취소 접수 후 증권사 내역을 확인하세요.',
                    ),
                    if (!confirmed && widget.ambiguousSymbolNote != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        widget.ambiguousSymbolNote!,
                        style: const TextStyle(
                          color: AppColors.warning,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('닫기'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(valid()),
                    child: const Text(
                      '취소 제출',
                      style: TextStyle(color: AppColors.statusError),
                    ),
                  ),
                ],
              );
            },
          ),
        ) ??
        false;
  }

  Future<void> _cancel(
    PendingOrder order, {
    required bool confirmed,
    AccountPendingReview? review,
  }) async {
    if (_cancelingOrderNo != null || !mounted) return;
    final accountRow = widget.accountOrder != null;
    final origin = ref.read(activeBrokerRepositoryProvider).asData?.value;
    final snapshot = ref.read(accountSnapshotProvider).asData?.value;
    if (origin == null ||
        snapshot == null ||
        !snapshot.pendingOrders.contains(order) ||
        (accountRow && (review == null || !identical(review.origin, origin)))) {
      return;
    }

    final service = ref.read(orderCancellationProvider);
    final key = cancelOrderKey(order);
    final attempt = cancelAttemptProvider(key);
    final generation = origin.isMock ? null : ref.read(attempt.future);

    bool isCurrent() {
      if (!mounted ||
          !identical(service, ref.read(orderCancellationProvider))) {
        return false;
      }
      final broker = ref.read(activeBrokerRepositoryProvider);
      final result = ref.read(accountSnapshotProvider);
      if (broker.isLoading ||
          broker.hasError ||
          result.isLoading ||
          result.hasError ||
          !identical(origin, broker.asData?.value) ||
          !identical(snapshot, result.asData?.value) ||
          !snapshot.hasPart(AccountQueryPart.pending) ||
          !identical(
            uniquePending(
              snapshot.pendingOrders,
              order,
              mockWithoutDate: origin.isMock,
            ),
            order,
          )) {
        return false;
      }
      if (!accountRow) return true;
      return review != null &&
          identical(widget.accountOrder, order) &&
          identical(review, ref.read(accountPendingReviewProvider(order))) &&
          ref
              .read(accountReadProvider)
              .isCurrent(review.snapshot, ref.read(orderClockProvider)());
    }

    // Only check for a free slot up to the durable claim. The claim itself
    // invalidates the attempt provider, but not the evidence above.
    bool unclaimed() {
      if (!mounted || _locked.containsKey((origin, key))) return false;
      if (service.sessionAttempt(origin, key) != null) return false;
      if (origin.isMock) return true;
      final record = ref.read(attempt);
      return identical(generation, ref.read(attempt.future)) &&
          !record.isLoading &&
          !record.hasError &&
          record.hasValue &&
          record.requireValue == null;
    }

    bool valid() => isCurrent() && unclaimed();
    if (!valid()) return;
    setState(() {
      _cancelingOrderNo = order.orderNo;
      _messageOrigin = origin;
      _lastOrder = cancelOrderKey(order);
      _resultMessage = null;
    });
    try {
      if (!await _confirm(
            order,
            origin,
            confirmed: confirmed,
            accountRow: accountRow,
            valid: valid,
          ) ||
          !valid()) {
        return;
      }
      setState(() => _sending = true);
      final result = await service.cancel(
        origin: origin,
        original: order,
        expectedOrderId: review?.orderId,
        isCurrent: isCurrent,
        isAttemptCurrent: unclaimed,
      );
      if (!isCurrent()) return;
      setState(() {
        _resultOk = true;
        _locked[(origin, cancelOrderKey(order))] = result.cancelOrderNo;
        _resultMessage = '취소 요청 접수 · ${result.cancelOrderNo} · 잔여 수량 확인 필요';
      });
      ref.invalidate(accountSnapshotProvider);
      if (widget.strategyId != null) {
        ref.invalidate(strategyTrackedOrderNosProvider(widget.strategyId!));
      }
    } catch (e) {
      if (!isCurrent()) return;
      setState(() {
        _resultOk = false;
        if (isOrderResultUnknown(e)) {
          _locked[(origin, cancelOrderKey(order))] = null;
        }
        _resultMessage = isOrderResultUnknown(e)
            ? '취소 결과 확인 중 · 증권사 미체결·체결 내역을 확인하세요.'
            : '취소 실패 · 계좌와 원주문 내역을 다시 확인하세요.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _cancelingOrderNo = null;
          _sending = false;
        });
      }
    }
  }

  Widget _action(
    PendingOrder order, {
    required bool confirmed,
    AccountPendingReview? review,
  }) {
    final accountRow = widget.accountOrder != null;
    final broker = ref.watch(activeBrokerRepositoryProvider);
    final origin = broker.isLoading || broker.hasError
        ? null
        : broker.asData?.value;
    final key = cancelOrderKey(order);
    final record = origin?.isMock == false && key.date != null
        ? ref.watch(cancelAttemptProvider(key))
        : null;
    final session = origin != null
        ? ref.watch(sessionCancelAttemptProvider((origin, key)))
        : null;
    final sent =
        session != null ||
        _locked.containsKey((origin, key)) ||
        (record != null &&
            !record.isLoading &&
            !record.hasError &&
            record.asData?.value != null);
    final snapshot = ref.watch(accountSnapshotProvider);
    final data = snapshot.asData?.value;
    final canCancel =
        !snapshot.isLoading &&
        !snapshot.hasError &&
        data?.hasPart(AccountQueryPart.pending) == true &&
        data!.pendingOrders.contains(order) &&
        (!accountRow || (review != null && identical(review.origin, origin))) &&
        identical(
          uniquePending(
            data.pendingOrders,
            order,
            mockWithoutDate: origin?.isMock == true,
          ),
          order,
        ) &&
        (origin?.isMock == true || key.date != null);
    final VoidCallback? action;
    final String label;
    if (sent && origin != null) {
      label = '취소 결과 확인';
      action = () => showCancelStatus(
        context,
        origin,
        key,
        receipt: _locked[(origin, key)],
      );
    } else if (record?.hasError == true) {
      label = '취소 기록 다시 조회';
      action = () => ref.invalidate(cancelAttemptProvider(key));
    } else {
      label = record?.isLoading == true
          ? '기록 확인 중…'
          : accountRow
          ? '이 주문 취소 검토'
          : '취소';
      action = origin != null && canCancel && record?.isLoading != true
          ? () => _cancel(order, confirmed: confirmed, review: review)
          : null;
    }
    return TextButton(
      key: ValueKey('pending-order-cancel-${widget.symbol}-${order.orderNo}'),
      onPressed: _cancelingOrderNo == null ? action : null,
      child: _sending && _cancelingOrderNo == order.orderNo
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(
              label,
              style: TextStyle(color: sent ? null : AppColors.statusError),
            ),
    );
  }

  Widget _orderRow(PendingOrder order, {required bool confirmed}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 4,
                  children: [
                    Text(
                      '${order.side == 'buy' ? '매수' : '매도'} '
                      '${order.remainingQty}주 · ${_priceLabel(order)}',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (confirmed) ...[
                      const SizedBox(width: 6),
                      const StatusChip(label: '확인됨', status: ChipStatus.ok),
                    ],
                  ],
                ),
                Text(
                  '주문번호 ${order.orderNo} · ${order.orderTime}',
                  style: DsTextStyles.caption,
                ),
              ],
            ),
          ),
          _action(order, confirmed: confirmed),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(accountSnapshotProvider);
    final broker = ref.watch(activeBrokerRepositoryProvider);
    final account = snapshot.asData?.value;
    final unavailable = snapshot.isLoading || broker.isLoading
        ? '미체결 조회 중…'
        : snapshot.hasError ||
              broker.hasError ||
              (account?.errors.isNotEmpty ?? false)
        ? '미체결 확인 실패 · 계좌를 다시 조회하세요.'
        : account == null || broker.asData?.value == null
        ? '연결된 계좌를 확인하세요.'
        : null;
    final exact = widget.accountOrder;
    if (exact != null) {
      final review = ref.watch(accountPendingReviewProvider(exact));
      if (unavailable != null || review == null) {
        return const Text('앱 원주문 대조 필요 · 증권사 내역 확인');
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _action(exact, confirmed: true, review: review),
          if (unavailable == null &&
              _resultMessage != null &&
              identical(broker.asData?.value, _messageOrigin))
            Text(_resultMessage!),
        ],
      );
    }
    final allOrders =
        (unavailable == null ? account!.pendingOrders : const <PendingOrder>[])
            .where((o) => o.symbol == widget.symbol)
            .toList(growable: false);

    final tracked = widget.strategyId == null
        ? null
        : ref.watch(strategyTrackedOrderNosProvider(widget.strategyId!));
    final confirmedOrderNos =
        tracked == null || tracked.isLoading || tracked.hasError
        ? const <String>{}
        : tracked.requireValue;

    final confirmedOrders = allOrders
        .where((o) => confirmedOrderNos.contains(o.orderNo))
        .toList(growable: false);
    final uncertainOrders = allOrders
        .where((o) => !confirmedOrderNos.contains(o.orderNo))
        .toList(growable: false);

    return SectionCard(
      key: ValueKey('pending-order-cancel-section-${widget.symbol}'),
      title: '${widget.symbol} 미체결 주문',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (unavailable != null) Text(unavailable),
          if (allOrders.isEmpty && unavailable == null)
            const Text('미체결 없음', style: DsTextStyles.caption)
          else if (broker.asData?.value != null && !snapshot.isLoading) ...[
            for (final order in confirmedOrders)
              _orderRow(order, confirmed: true),
            if (uncertainOrders.isNotEmpty) ...[
              if (widget.ambiguousSymbolNote != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpacing.xs),
                  child: Text(
                    widget.ambiguousSymbolNote!,
                    style: const TextStyle(
                      color: AppColors.warning,
                      fontSize: 11,
                      height: 1.35,
                    ),
                  ),
                ),
              for (final order in uncertainOrders)
                _orderRow(order, confirmed: false),
            ],
          ],
          if (_lastOrder case final key?
              when unavailable == null &&
                  identical(broker.asData?.value, _messageOrigin) &&
                  _locked.containsKey((_messageOrigin, key)) &&
                  !allOrders.any((o) => cancelOrderKey(o) == key))
            TextButton(
              onPressed: () => showCancelStatus(
                context,
                _messageOrigin!,
                key,
                receipt: _locked[(_messageOrigin, key)],
              ),
              child: const Text('취소 결과 확인'),
            ),
          if (unavailable == null &&
              _resultMessage != null &&
              identical(broker.asData?.value, _messageOrigin))
            Text(
              _resultMessage!,
              style: TextStyle(
                color: _resultOk ? AppColors.statusOk : AppColors.statusError,
                fontSize: 12,
              ),
            ),
        ],
      ),
    );
  }
}
