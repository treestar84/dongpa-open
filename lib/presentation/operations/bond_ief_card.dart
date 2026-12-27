import '../../domain/orders/manual_order_approval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_error_mapper.dart' show formatOrderSubmitFailure;
import '../../domain/bondief/bond_ief_config.dart';
import '../../domain/bondief/bond_ief_types.dart';
import '../../domain/broker/broker_types.dart';
import '../../providers/bondief_provider.dart';
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/order_coordinator_provider.dart';
import '../design_system/ds_components.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import '../widgets/section_card.dart';

// ── 요약 카드 ─────────────────────────────────────────────────────────────────

class BondIefSummaryCard extends ConsumerWidget {
  const BondIefSummaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stateValue = ref.watch(bondIefStateProvider);
    return SectionCard(
      key: const ValueKey('bond-ief-summary-card'),
      title: '중기국채 전환(IEF)',
      child: AsyncValueView<BondIefState>(
        value: stateValue,
        onRetry: () {
          ref.invalidate(bondIefPriceDataProvider);
          ref.invalidate(bondIefStateProvider);
        },
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (state) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                state.lastPriceDate != null
                    ? '${state.lastPriceDate} 종가 기준'
                    : '가격 데이터 없음',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DsMetricTile(
                      label: '보유 주수',
                      value: '${state.holdingQty}주',
                      accent: AppColors.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsMetricTile(
                      label: '평균단가',
                      value: state.holdingQty > 0
                          ? '\$${state.avgCost.toStringAsFixed(2)}'
                          : '-',
                      accent: AppColors.info,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DsMetricTile(
                      label: '평가액',
                      value: '\$${state.evaluationAmount.toStringAsFixed(2)}',
                      accent: AppColors.positive,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsMetricTile(
                      label: '분배 누계',
                      value: '\$${state.totalDividends.toStringAsFixed(2)}',
                      accent: AppColors.warning,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

// ── 분배 리마인더 카드 ────────────────────────────────────────────────────────

class BondIefDividendReminderCard extends ConsumerStatefulWidget {
  const BondIefDividendReminderCard({super.key});

  @override
  ConsumerState<BondIefDividendReminderCard> createState() =>
      _BondIefDividendReminderCardState();
}

class _BondIefDividendReminderCardState
    extends ConsumerState<BondIefDividendReminderCard> {
  bool _formOpen = false;
  bool _saving = false;
  String? _resultMessage;
  bool _resultIsError = false;
  final _dateCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();

  @override
  void dispose() {
    _dateCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _acknowledge() async {
    final now = ref.read(dongpaNowProvider);
    await ref
        .read(bondIefStoreProvider)
        .saveDividendReminderState(
          BondIefDividendReminderState(lastNotifiedMonth: bondIefMonthKey(now)),
        );
    ref.invalidate(bondIefDividendReminderProvider);
    ref.invalidate(bondIefStateProvider);
  }

  Future<void> _submitDividend() async {
    final date = _dateCtrl.text.trim();
    final amount = double.tryParse(_amountCtrl.text.trim());
    if (date.isEmpty || amount == null || amount <= 0) {
      setState(() {
        _resultMessage = '날짜와 0보다 큰 금액을 입력하세요.';
        _resultIsError = true;
      });
      return;
    }

    setState(() => _saving = true);
    try {
      await ref
          .read(bondIefStoreProvider)
          .appendLedger(
            BondIefLedgerEntry(
              date: date,
              type: BondIefLedgerEntryType.dividend,
              qty: 0,
              price: 0,
              amount: amount,
              note: '수동 입력',
            ),
          );
      ref.invalidate(bondIefLedgerProvider);
      ref.invalidate(bondIefStateProvider);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _formOpen = false;
        _resultMessage = '분배 $amount 기록됨';
        _resultIsError = false;
        _dateCtrl.clear();
        _amountCtrl.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _resultMessage = '분배 기록 실패: $e';
        _resultIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final reminderValue = ref.watch(bondIefStateProvider);
    return SectionCard(
      key: const ValueKey('bond-ief-dividend-card'),
      title: '분배 리마인더',
      child: AsyncValueView<BondIefState>(
        value: reminderValue,
        onRetry: () => ref.invalidate(bondIefStateProvider),
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (state) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state.pendingDividendReminder)
                Container(
                  key: const ValueKey('bond-ief-dividend-banner'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '이번 달 IEF 분배를 확인했나요? 수령했다면 아래에서 기록하세요.',
                        style: TextStyle(
                          color: AppColors.warning,
                          fontSize: 12,
                          height: 1.35,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      DsButton(
                        key: const ValueKey('bond-ief-dividend-ack'),
                        label: '확인',
                        icon: Icons.check_circle_outline,
                        onPressed: _acknowledge,
                      ),
                    ],
                  ),
                )
              else
                const Text(
                  '이번 달 분배 확인 완료',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              const SizedBox(height: 10),
              if (!_formOpen)
                DsButton(
                  key: const ValueKey('bond-ief-dividend-add'),
                  label: '분배 수동 입력',
                  icon: Icons.add,
                  tone: DsButtonTone.secondary,
                  onPressed: () => setState(() => _formOpen = true),
                )
              else ...[
                TextField(
                  key: const ValueKey('bond-ief-dividend-date-field'),
                  controller: _dateCtrl,
                  decoration: const InputDecoration(
                    labelText: '분배일 (yyyy-MM-dd)',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const ValueKey('bond-ief-dividend-amount-field'),
                  controller: _amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: '분배 금액(\$)'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DsButton(
                        key: const ValueKey('bond-ief-dividend-cancel'),
                        label: '취소',
                        tone: DsButtonTone.secondary,
                        onPressed: _saving
                            ? null
                            : () => setState(() => _formOpen = false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DsButton(
                        key: const ValueKey('bond-ief-dividend-submit'),
                        label: _saving ? '저장 중' : '저장',
                        icon: Icons.save_outlined,
                        onPressed: _saving ? null : _submitDividend,
                      ),
                    ),
                  ],
                ),
              ],
              if (_resultMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _resultMessage!,
                  key: const ValueKey('bond-ief-dividend-result'),
                  style: TextStyle(
                    color: _resultIsError
                        ? AppColors.statusError
                        : AppColors.statusOk,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

// ── 주문 카드 ─────────────────────────────────────────────────────────────────

class BondIefOrderCard extends ConsumerStatefulWidget {
  const BondIefOrderCard({super.key, required this.runMode});

  final String runMode;

  @override
  ConsumerState<BondIefOrderCard> createState() => _BondIefOrderCardState();
}

class _BondIefOrderCardState extends ConsumerState<BondIefOrderCard> {
  bool _submitting = false;
  String? _resultMessage;
  bool _resultIsError = false;

  @override
  Widget build(BuildContext context) {
    // 큰루프 OrderCoordinator를 이 카드가 떠 있는 동안 계속 계산해 둔다
    // (게이팅이 승인 시점에 캐시된 값을 즉시 참조할 수 있도록 — 값 자체는
    // 여기서 쓰지 않는다).
    ref.watch(bigloopCoordinationProvider);
    final stateValue = ref.watch(bondIefStateProvider);
    final isPreviewOnly = widget.runMode == 'preview_only';
    return SectionCard(
      key: const ValueKey('bond-ief-order-card'),
      title: '다음 예정 주문',
      child: AsyncValueView<BondIefState>(
        value: stateValue,
        onRetry: () => ref.invalidate(bondIefStateProvider),
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (state) {
          final config = ref
              .watch(bondIefConfigProvider)
              .maybeWhen(
                data: (value) => value,
                orElse: () => BondIefConfig.defaultConfig,
              );
          final lines = state.orderLines;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (lines.isEmpty)
                const Text(
                  '다음 거래일 예정 주문이 없습니다.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                )
              else
                for (var i = 0; i < lines.length; i++) ...[
                  _BondIefOrderLineTile(line: lines[i]),
                  if (i < lines.length - 1) const SizedBox(height: 10),
                ],
              const SizedBox(height: 14),
              if (isPreviewOnly)
                Container(
                  key: const ValueKey('bond-ief-order-preview-blocked'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Text(
                    '중기국채 전환 루프는 미리보기 전용입니다 — 주문 전송이 차단됩니다. 설정 탭에서 실행 모드를 올린 뒤 사용하세요.',
                    style: TextStyle(
                      color: AppColors.warning,
                      fontSize: 12,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              if (_resultMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _resultMessage!,
                  key: const ValueKey('bond-ief-order-result'),
                  style: TextStyle(
                    color: _resultIsError
                        ? AppColors.statusError
                        : AppColors.statusOk,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DsButton(
                      key: const ValueKey('bond-ief-order-reject'),
                      label: '거절',
                      tone: DsButtonTone.secondary,
                      onPressed: (isPreviewOnly || lines.isEmpty || _submitting)
                          ? null
                          : () => setState(() {
                              _resultMessage = '주문을 거절했습니다 — 다음 리밸런싱일에 재평가됩니다.';
                              _resultIsError = false;
                            }),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsButton(
                      key: const ValueKey('bond-ief-order-approve'),
                      label: _submitting ? '전송 중' : '승인 · LOC 제출',
                      icon: Icons.send_outlined,
                      onPressed: (isPreviewOnly || lines.isEmpty || _submitting)
                          ? null
                          : () => _submit(lines, config),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _submit(
    List<BondIefOrderLine> lines,
    BondIefConfig config,
  ) async {
    setState(() {
      _submitting = true;
      _resultMessage = null;
      _resultIsError = false;
    });

    try {
      final repo = await ref.read(
        orderSubmissionRepositoryProvider('bond_ief').future,
      );
      final brokerConfig = await ref.read(
        activeBrokerConfigStatusProvider.future,
      );
      if (!brokerConfig.isConfigured) {
        _setResult(
          '${brokerConfig.brokerId.displayName} 설정이 필요합니다 — 계좌 탭에서 API 키를 등록하세요.',
          isError: true,
        );
        return;
      }
      if (repo == null) {
        _setResult('주문 리포지토리를 사용할 수 없습니다.', isError: true);
        return;
      }
      final exchange = brokerConfig.isMock ? 'NASD' : 'AMEX';
      if (!mounted) return;
      final confirmed = await _confirm(lines);
      if (!confirmed || !mounted) {
        if (mounted) setState(() => _submitting = false);
        return;
      }
      final approvedAt = DateTime.now();
      var submittedCount = 0;
      final blockedMessages = <String>[];
      for (final line in lines) {
        final side = line.orderType.contains('매수') ? 'buy' : 'sell';
        // 큰루프 OrderCoordinator 게이팅 — 추가 안전망일 뿐이다. 계산이 안
        // 되거나 예외/타임아웃이 나면 fail-open으로 기존 제출 로직을 그대로
        // 진행한다.
        final gate = readCoordinationGate(
          ref,
          strategyId: bondIefStrategyId,
          sourceRef: line.sourceDate,
          isBuy: side == 'buy',
          requestedQty: line.qty,
        );
        if (gate.blocked) {
          blockedMessages.add(gate.blockReason ?? '큰루프 조정으로 이 주문은 차단되었습니다.');
          continue;
        }
        final qty = gate.adjustedQty ?? line.qty;
        if (qty != line.qty) {
          blockedMessages.add('승인 이후 수량이 변경되었습니다. 계획을 새로고침하고 다시 승인하세요.');
          continue;
        }
        await submitManuallyApprovedOrder(
          repo,
          approvedAt: approvedAt,
          symbol: config.symbol,
          exchange: exchange,
          side: side,
          qty: qty.toString(),
          price: line.price.toStringAsFixed(2),
          method: 'LOC',
        );
        await ref
            .read(bondIefStoreProvider)
            .appendLedger(
              BondIefLedgerEntry(
                date: line.sourceDate,
                type: side == 'buy'
                    ? BondIefLedgerEntryType.buy
                    : BondIefLedgerEntryType.sell,
                qty: side == 'buy' ? qty : -qty,
                price: line.price,
                amount: line.price * qty,
                note: line.reason,
              ),
            );
        submittedCount++;
      }
      if (!mounted) return;
      if (submittedCount == 0 && blockedMessages.isNotEmpty) {
        _setResult(blockedMessages.join(' '), isError: true);
        return;
      }
      final suffix = blockedMessages.isEmpty
          ? ''
          : ' (${blockedMessages.join(' ')})';
      _setResult(
        'LOC 주문 전송됨 — $submittedCount건 ($exchange)$suffix',
        isError: false,
      );
      ref.invalidate(bondIefLedgerProvider);
      ref.invalidate(bondIefStateProvider);
    } catch (e) {
      _setResult('주문 실패: ${formatOrderSubmitFailure(e)}', isError: true);
    }
  }

  void _setResult(String message, {required bool isError}) {
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _resultMessage = message;
      _resultIsError = isError;
    });
  }

  Future<bool> _confirm(List<BondIefOrderLine> lines) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('bond-ief-order-confirm-dialog'),
        title: const Text('IEF LOC 주문 제출'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines) _BondIefConfirmRow(line: line),
            const SizedBox(height: 8),
            const Text(
              'IEF LOC(지정가 종가) 주문을 전송합니다.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('bond-ief-order-confirm-submit'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('LOC 제출'),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

class _BondIefConfirmRow extends StatelessWidget {
  const _BondIefConfirmRow({required this.line});

  final BondIefOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType.contains('매수');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            line.orderType,
            style: TextStyle(
              color: isBuy ? AppColors.buy : AppColors.sell,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${line.qty}주 · \$${line.price.toStringAsFixed(2)}',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }
}

class _BondIefOrderLineTile extends StatelessWidget {
  const _BondIefOrderLineTile({required this.line});

  final BondIefOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType.contains('매수');
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  line.orderType,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'IEF · ${line.qty}주 · \$${line.price.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${line.reason} · 기준일 ${line.sourceDate}',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
