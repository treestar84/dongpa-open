import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../domain/account/account_evidence.dart';
import '../../domain/account/account_models.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/broker_provider.dart';
import '../../providers/daytime_pre_approval_provider.dart';
import '../../providers/order_color_mode_provider.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/korean_text.dart';
import '../widgets/money_text.dart';

/// Time out the displayed cash and implied exchange rate even when a dialog
/// stays open and the account provider does not rebuild. One timer per snapshot.
final _ticketBalance = Provider.autoDispose
    .family<AccountBalance?, AccountSnapshot?>((ref, snapshot) {
      if (snapshot == null ||
          snapshot.errors.isNotEmpty ||
          !snapshot.hasPart(AccountQueryPart.balance)) {
        return null;
      }
      final clock = ref.watch(orderClockProvider);
      final age = clock().toUtc().difference(snapshot.fetchedAt.toUtc());
      if (age.isNegative || age >= accountPlanningMaxAge) return null;
      final expires = Timer(accountPlanningMaxAge - age, ref.invalidateSelf);
      ref.onDispose(expires.cancel);
      return snapshot.balance;
    });

/// Expose amounts only when their basis is available. A stop-day MOC carries
/// the historical entry price in the strategy model, never a known fill.
class TicketAmounts extends ConsumerWidget {
  const TicketAmounts({
    super.key,
    required this.line,
    required this.referenceClose,
    required this.snapshot,
    this.quantity,
  });

  final DongpaOrderLine line;
  final double? referenceClose;
  final AccountSnapshot? snapshot;
  final int? quantity;

  double? _impliedFx(AccountBalance balance) {
    final reference = balance.usdKrwReferenceRate;
    if (reference != null &&
        reference.isFinite &&
        reference >= 800 &&
        reference <= 2500) {
      return reference;
    }
    for (final (won, usd) in [
      (balance.totalEvalKrw, balance.totalEvalUsd),
      (balance.totalDepositKrw, balance.totalDepositUsd),
    ]) {
      if (won == null || usd == null || usd <= 0) continue;
      final rate = won / usd;
      if (rate.isFinite && rate >= 800 && rate <= 2500) return rate;
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isBuy = line.orderType.startsWith('BUY');
    final isMoc = line.orderType.endsWith('MOC');
    final total = line.price * (quantity ?? line.qty);
    final close = referenceClose;
    final balance = ref.watch(_ticketBalance(snapshot));
    final rate = balance == null ? null : _impliedFx(balance);
    final cash =
        balance != null &&
            balance.cashUsdVerified &&
            balance.cashUsd.isFinite &&
            balance.cashUsd >= 0
        ? balance.cashUsd
        : null;
    final gap = close == null || !close.isFinite || close <= 0
        ? null
        : (line.price / close - 1) * 100;
    final estimate = !isMoc && total.isFinite && total > 0;
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 13,
      height: 1.45,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!estimate)
          Text(
            isMoc ? '종가 시장가 · 체결 금액 미정' : '주문 금액 확인 필요',
            style: theme.textTheme.titleMedium,
          )
        else ...[
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                formatUsd(total),
                style: DsTextStyles.value.copyWith(
                  fontSize: 20,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              Text(
                rate == null ? '원화 환산 불가' : '약 ${formatKrw(total * rate)}',
                style: secondary,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            gap == null
                ? '기준종가 확인 불가'
                : '종가 ${formatUsd(close!)} 대비 ${gap >= 0 ? '+' : ''}${gap.toStringAsFixed(1)}%',
            style: secondary,
          ),
          if (isBuy && cash != null && cash >= total)
            Wrap(
              spacing: 8,
              children: [
                Text('매수 후 약 ${formatUsd(cash - total)} 잔여', style: secondary),
                Text('비용 제외', style: secondary),
              ],
            )
          else if (isBuy)
            Text(
              cash == null
                  ? '최근 예수금 확인 필요'
                  : '예수금 ${formatUsd(total - cash)} 부족',
              style: cash != null
                  ? secondary?.copyWith(color: AppColors.warning)
                  : secondary,
            ),
        ],
      ],
    );
  }
}

class OrderPaletteButton extends ConsumerWidget {
  const OrderPaletteButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(orderColorModeProvider);
    return Tooltip(
      message: mode == OrderColorMode.korean
          ? '매수 빨강 · 매도 파랑. 미국식으로 전환'
          : '매수 초록 · 매도 빨강. 한국식으로 전환',
      child: TextButton.icon(
        key: const ValueKey('today-order-color-mode-toggle'),
        onPressed: () => ref.read(orderColorModeProvider.notifier).toggle(),
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: Icon(Icons.palette_outlined, size: 18, color: mode.buyColor()),
        label: Text(mode.shortLabel),
      ),
    );
  }
}

/// A saved plan can only add information to the ticket. Neither the notifier
/// nor this widget has access to the order submission path.
class PlanReview extends ConsumerStatefulWidget {
  const PlanReview({
    super.key,
    required this.state,
    required this.regular,
    required this.priceReady,
    this.adjusted = false,
  });
  final DongpaState state;
  final bool regular, priceReady, adjusted;

  @override
  ConsumerState<PlanReview> createState() => _PlanReviewState();
}

class _PlanReviewState extends ConsumerState<PlanReview> {
  bool _busy = false;
  String? _error;

  Future<void> _update(Future<bool> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await change();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) _error = '기기에 변경을 저장하지 못했습니다. 다시 시도하세요.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(daytimePreApprovalProvider);
    if (saved == null && widget.regular) return const SizedBox.shrink();
    final clock = ref.watch(orderClockProvider);
    final day = reviewTradingDay(clock(), regular: widget.regular);
    final scope = ref.watch(orderAccountScopeProvider).asData?.value;
    final state = widget.state;
    final digest = computeDongpaOrderLinesDigest(
      state.orderLines,
      scope: scope,
      tradingDay: day,
      referenceClose: state.boardSummary.latestPrice,
    );
    final ready =
        digest != null &&
        day != null &&
        widget.priceReady &&
        state.records.lastOrNull?.date == day;
    final matched =
        ready &&
        saved != null &&
        saved.matches(digest, day, clock()) &&
        !widget.adjusted;
    final title = matched
        ? (widget.regular ? '낮에 검토한 계획과 일치' : '낮 사전승인 저장 완료')
        : !ready
        ? '계좌·대상 거래일·종가 확인 필요'
        : widget.adjusted
        ? '수량 또는 제출 대상이 조정됐습니다'
        : saved != null
        ? '저장한 계획과 다릅니다'
        : '낮 사전승인';
    final notifier = ref.read(daytimePreApprovalProvider.notifier);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                matched ? Icons.check_circle_outline : Icons.bookmark_border,
                color: matched ? AppColors.statusOk : AppColors.textSecondary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              if (day != null) Text('미국 거래일 $day'),
              if (matched) Text('기기 저장 ${localMinuteStamp(saved.savedAt)}'),
            ],
          ),
          const SizedBox(height: 4),
          KoreanText(
            widget.regular
                ? '최종 수량과 금액을 확인하세요.'
                : '기기에만 저장합니다. 전송하려면 미국 정규장에 직접 승인하세요.',
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: AppColors.warning)),
          if (_busy) const LinearProgressIndicator(),
          if (!widget.regular && ready && !matched)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: FilledButton.icon(
                key: const ValueKey('today-daytime-preapprove-button'),
                onPressed: _busy
                    ? null
                    : () => _update(
                        () => notifier.save(
                          digest: digest,
                          tradingDay: day,
                          now: clock(),
                        ),
                      ),
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                icon: const Icon(Icons.bookmark_add_outlined),
                label: Text(saved == null ? '검토한 계획 저장' : '새 계획으로 저장'),
              ),
            ),
          if (saved != null)
            TextButton(
              key: const ValueKey('today-daytime-preapprove-clear'),
              onPressed: _busy ? null : () => _update(notifier.clear),
              child: const Text('저장한 계획 해제'),
            ),
        ],
      ),
    );
  }
}
