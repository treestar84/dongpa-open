import '../../domain/orders/manual_order_approval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_error_mapper.dart' show formatOrderSubmitFailure;
import '../../domain/broker/broker_types.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_tqqq_provider.dart';
import '../../providers/order_coordinator_provider.dart';
import '../design_system/ds_components.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/async_value_view.dart';
import '../widgets/section_card.dart';

// ── 동파법 TQQQ(위험 슬리브 다변화, M4) 카드 ─────────────────────────────────
//
// dongpa_soxl의 `DongpaLiveOrderSection`(후보 선택·수동 fallback·세션 로그를
// 갖춘 완결형 게이트)을 그대로 복제하지 않는다 — 이 슬리브는 preview_only로
// 시작하는 신규 실행모듈이라, bond_sgov/bond_ief/gold_gld와 동일한 단순
// 주문카드(주문 목록 + 승인/거절 + 확인 다이얼로그) 수준으로 시작한다. 사다리를
// 올리며 실사용 피드백이 쌓이면 그때 세션 로그·후보 선택 UI 확장을 고려한다.

String _dongpaTqqqSide(String orderType) =>
    orderType.startsWith('BUY') ? 'buy' : 'sell';

String _dongpaTqqqMethod(String orderType) =>
    orderType.endsWith('MOC') ? 'MOC' : 'LOC';

String _dongpaTqqqOrderLabel(String orderType) {
  final side = _dongpaTqqqSide(orderType) == 'buy' ? '매수' : '매도';
  final method = _dongpaTqqqMethod(orderType);
  return '$method $side';
}

class DongpaTqqqSummaryCard extends ConsumerWidget {
  const DongpaTqqqSummaryCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stateValue = ref.watch(dongpaTqqqStateProvider);
    return SectionCard(
      key: const ValueKey('dongpa-tqqq-summary-card'),
      title: '동파법 TQQQ',
      child: AsyncValueView<DongpaState>(
        value: stateValue,
        onRetry: () => ref.invalidate(dongpaTqqqStateProvider),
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
                      label: '국면',
                      value: state.currentMode == 'AG' ? '공격(AG)' : '안전(SF)',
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
                      label: '운용 자본',
                      value: '\$${state.currentCapital.toStringAsFixed(2)}',
                      accent: AppColors.positive,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsMetricTile(
                      label: '누적 실현손익',
                      value: '\$${state.totalRealizedPnl.toStringAsFixed(2)}',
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

class DongpaTqqqOrderCard extends ConsumerStatefulWidget {
  const DongpaTqqqOrderCard({super.key, required this.runMode});

  final String runMode;

  @override
  ConsumerState<DongpaTqqqOrderCard> createState() =>
      _DongpaTqqqOrderCardState();
}

class _DongpaTqqqOrderCardState extends ConsumerState<DongpaTqqqOrderCard> {
  bool _submitting = false;
  String? _resultMessage;
  bool _resultIsError = false;

  @override
  Widget build(BuildContext context) {
    ref.watch(bigloopCoordinationProvider);
    final stateValue = ref.watch(dongpaTqqqStateProvider);
    final isPreviewOnly = widget.runMode == 'preview_only';
    return SectionCard(
      key: const ValueKey('dongpa-tqqq-order-card'),
      title: '다음 예정 주문',
      child: AsyncValueView<DongpaState>(
        value: stateValue,
        onRetry: () => ref.invalidate(dongpaTqqqStateProvider),
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (state) {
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
                  _DongpaTqqqOrderLineTile(line: lines[i]),
                  if (i < lines.length - 1) const SizedBox(height: 10),
                ],
              const SizedBox(height: 14),
              if (isPreviewOnly)
                Container(
                  key: const ValueKey('dongpa-tqqq-order-preview-blocked'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Text(
                    '동파법 TQQQ는 미리보기 전용입니다 — 주문 전송이 차단됩니다. 설정 탭에서 실행 모드를 올린 뒤 사용하세요.',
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
                  key: const ValueKey('dongpa-tqqq-order-result'),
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
                      key: const ValueKey('dongpa-tqqq-order-reject'),
                      label: '거절',
                      tone: DsButtonTone.secondary,
                      onPressed: (isPreviewOnly || lines.isEmpty || _submitting)
                          ? null
                          : () => setState(() {
                              _resultMessage = '주문을 거절했습니다 — 다음 운영일에 재계산됩니다.';
                              _resultIsError = false;
                            }),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsButton(
                      key: const ValueKey('dongpa-tqqq-order-approve'),
                      label: _submitting ? '전송 중' : '승인 · 주문 제출',
                      icon: Icons.send_outlined,
                      onPressed: (isPreviewOnly || lines.isEmpty || _submitting)
                          ? null
                          : () => _submit(lines),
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

  Future<void> _submit(List<DongpaOrderLine> lines) async {
    setState(() {
      _submitting = true;
      _resultMessage = null;
      _resultIsError = false;
    });

    try {
      final repo = await ref.read(
        orderSubmissionRepositoryProvider('dongpa_tqqq').future,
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
        final gate = readCoordinationGate(
          ref,
          strategyId: dongpaTqqqStrategyId,
          sourceRef: line.sourceDate,
          isBuy: line.orderType.startsWith('BUY'),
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
          symbol: 'TQQQ',
          exchange: exchange,
          side: _dongpaTqqqSide(line.orderType),
          qty: qty.toString(),
          price: line.brokerPrice,
          method: _dongpaTqqqMethod(line.orderType),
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
        '주문 전송됨 — $submittedCount건 ($exchange)$suffix',
        isError: false,
      );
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

  Future<bool> _confirm(List<DongpaOrderLine> lines) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('dongpa-tqqq-order-confirm-dialog'),
        title: const Text('TQQQ 주문 제출'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines) _DongpaTqqqConfirmRow(line: line),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('dongpa-tqqq-order-confirm-submit'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('제출'),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

class _DongpaTqqqConfirmRow extends StatelessWidget {
  const _DongpaTqqqConfirmRow({required this.line});

  final DongpaOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = _dongpaTqqqSide(line.orderType) == 'buy';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _dongpaTqqqOrderLabel(line.orderType),
            style: TextStyle(
              color: isBuy ? AppColors.buy : AppColors.sell,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${line.qty}주 · ${formatDongpaUnit(line)}',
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

class _DongpaTqqqOrderLineTile extends StatelessWidget {
  const _DongpaTqqqOrderLineTile({required this.line});

  final DongpaOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = _dongpaTqqqSide(line.orderType) == 'buy';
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
                  _dongpaTqqqOrderLabel(line.orderType),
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
                  'TQQQ · ${line.qty}주 · ${formatDongpaUnit(line)}',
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
            '기준일 ${line.sourceDate}',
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
