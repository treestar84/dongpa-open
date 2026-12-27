import '../../domain/orders/manual_order_approval.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_error_mapper.dart' show formatOrderSubmitFailure;
import '../../domain/breakout/breakout_config.dart';
import '../../domain/breakout/breakout_types.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/regime/regime_models.dart';
import '../../providers/breakout_provider.dart';
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/order_coordinator_provider.dart';
import '../../providers/regime_provider.dart';
import '../design_system/ds_components.dart';
import '../regime/regime_ui_common.dart';
import '../theme/colors.dart';
import '../widgets/async_value_view.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';

// ── 설정 카드 ─────────────────────────────────────────────────────────────────

class BreakoutConfigCard extends ConsumerStatefulWidget {
  const BreakoutConfigCard({super.key});

  @override
  ConsumerState<BreakoutConfigCard> createState() => _BreakoutConfigCardState();
}

class _BreakoutConfigCardState extends ConsumerState<BreakoutConfigCard> {
  final _formKey = GlobalKey<FormState>();
  final _entryChannelCtrl = TextEditingController();
  final _exitChannelCtrl = TextEditingController();
  final _atrPeriodCtrl = TextEditingController();
  final _riskRateCtrl = TextEditingController();
  final _stopMultipleCtrl = TextEditingController();
  final _maxUnitsCtrl = TextEditingController();
  final _pyramidSpacingCtrl = TextEditingController();

  bool _isDirty = false;
  bool _isSaving = false;
  bool _isSyncing = false;
  bool _submitted = false;
  String? _loadedSignature;
  String? _saveMessage;

  @override
  void dispose() {
    _entryChannelCtrl.dispose();
    _exitChannelCtrl.dispose();
    _atrPeriodCtrl.dispose();
    _riskRateCtrl.dispose();
    _stopMultipleCtrl.dispose();
    _maxUnitsCtrl.dispose();
    _pyramidSpacingCtrl.dispose();
    super.dispose();
  }

  void _syncFromConfig(BreakoutConfig config) {
    final signature = config.toJson().toString();
    if (_isDirty && _loadedSignature != null) return;
    if (_loadedSignature == signature) return;

    _isSyncing = true;
    try {
      _entryChannelCtrl.text = config.entryChannelDays.toString();
      _exitChannelCtrl.text = config.exitChannelDays.toString();
      _atrPeriodCtrl.text = config.atrPeriod.toString();
      _riskRateCtrl.text = _fmtPercent(config.riskPerTradeRate);
      _stopMultipleCtrl.text = _fmtNum(config.stopLossAtrMultiple);
      _maxUnitsCtrl.text = config.maxUnits.toString();
      _pyramidSpacingCtrl.text = _fmtNum(config.pyramidSpacingAtrMultiple);
      _loadedSignature = signature;
      _isDirty = false;
    } finally {
      _isSyncing = false;
    }
  }

  void _markDirty() {
    if (_isSyncing || _isDirty) return;
    setState(() {
      _isDirty = true;
      _saveMessage = null;
    });
  }

  Future<void> _save(BreakoutConfig base) async {
    setState(() => _submitted = true);
    if (!_formKey.currentState!.validate()) return;

    final config = base.copyWith(
      entryChannelDays: int.parse(_entryChannelCtrl.text.trim()),
      exitChannelDays: int.parse(_exitChannelCtrl.text.trim()),
      atrPeriod: int.parse(_atrPeriodCtrl.text.trim()),
      riskPerTradeRate: _parsePercent(_riskRateCtrl.text)!,
      stopLossAtrMultiple: double.parse(_stopMultipleCtrl.text.trim()),
      maxUnits: int.parse(_maxUnitsCtrl.text.trim()),
      pyramidSpacingAtrMultiple: double.parse(_pyramidSpacingCtrl.text.trim()),
    );

    setState(() => _isSaving = true);
    try {
      await ref.read(breakoutConfigRepositoryProvider).save(config);
      ref.invalidate(breakoutConfigProvider);
      ref.invalidate(breakoutStateProvider);
      if (!mounted) return;
      setState(() {
        _isDirty = false;
        _isSaving = false;
        _saveMessage = '저장됨 — 돌파 상태가 새 설정으로 재계산됩니다';
        _loadedSignature = null;
      });
      _syncFromConfig(config);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _saveMessage = '저장 실패: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final configValue = ref.watch(breakoutConfigProvider);
    return SectionCard(
      key: const ValueKey('breakout-config-card'),
      title: '돌파매매 설정',
      trailing: _isDirty
          ? const Text(
              '미저장',
              style: TextStyle(color: AppColors.warning, fontSize: 11),
            )
          : null,
      child: AsyncValueView<BreakoutConfig>(
        value: configValue,
        onRetry: () => ref.invalidate(breakoutConfigProvider),
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (config) {
          _syncFromConfig(config);
          return Form(
            key: _formKey,
            autovalidateMode: _submitted
                ? AutovalidateMode.onUserInteraction
                : AutovalidateMode.disabled,
            onChanged: _markDirty,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _BreakoutRegimeBadgeRow(),
                const SizedBox(height: 14),
                const _ConfigLabel('채널'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _NumField(
                        fieldKey: const ValueKey(
                          'breakout-config-entry-channel',
                        ),
                        controller: _entryChannelCtrl,
                        label: '진입 채널(일)',
                        validator: (v) => _validatePositiveInt(v, '진입 채널'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _NumField(
                        fieldKey: const ValueKey(
                          'breakout-config-exit-channel',
                        ),
                        controller: _exitChannelCtrl,
                        label: '청산 채널(일)',
                        validator: (v) => _validatePositiveInt(v, '청산 채널'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const _ConfigLabel('변동성·리스크'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _NumField(
                        fieldKey: const ValueKey('breakout-config-atr-period'),
                        controller: _atrPeriodCtrl,
                        label: 'ATR 기간(N)',
                        validator: (v) => _validatePositiveInt(v, 'ATR 기간'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _NumField(
                        fieldKey: const ValueKey('breakout-config-risk-rate'),
                        controller: _riskRateCtrl,
                        label: '리스크율(%)',
                        decimal: true,
                        validator: (v) => _validatePercent(v, '리스크율'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                DsExpandable(
                  title: '유닛·손절 고급',
                  subtitle: '손절 배수 · 최대 유닛 · 피라미딩 간격',
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _NumField(
                            fieldKey: const ValueKey(
                              'breakout-config-stop-multiple',
                            ),
                            controller: _stopMultipleCtrl,
                            label: '손절 배수(×N)',
                            decimal: true,
                            validator: (v) =>
                                _validatePositiveDouble(v, '손절 배수'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _NumField(
                            fieldKey: const ValueKey(
                              'breakout-config-max-units',
                            ),
                            controller: _maxUnitsCtrl,
                            label: '최대 유닛',
                            validator: (v) => _validatePositiveInt(v, '최대 유닛'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _NumField(
                      fieldKey: const ValueKey(
                        'breakout-config-pyramid-spacing',
                      ),
                      controller: _pyramidSpacingCtrl,
                      label: '피라미딩 간격(×N)',
                      decimal: true,
                      validator: (v) => _validatePositiveDouble(v, '피라미딩 간격'),
                    ),
                  ],
                ),
                if (_saveMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _saveMessage!,
                    style: TextStyle(
                      color: _saveMessage!.startsWith('저장 실패')
                          ? AppColors.statusError
                          : AppColors.statusOk,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                DsButton(
                  key: const ValueKey('breakout-config-save'),
                  label: _isSaving ? '저장 중' : '저장',
                  icon: Icons.save_outlined,
                  onPressed: _isSaving || !_isDirty
                      ? null
                      : () => _save(config),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 레짐 레벨 배지 + riskOff/defensive일 때 "신규 진입 유의" 상태 배지. 표시만
/// 한다 — 돌파 파라미터 자동 조정·주문 자동 차단은 이번 범위 밖(L1).
class _BreakoutRegimeBadgeRow extends ConsumerWidget {
  const _BreakoutRegimeBadgeRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref
        .watch(regimeConfirmationProvider)
        .maybeWhen(data: (value) => value.resolvedLevel, orElse: () => null);
    if (level == null) return const SizedBox.shrink();

    final cautious =
        level == RegimeLevel.riskOff || level == RegimeLevel.defensive;
    return Row(
      key: const ValueKey('breakout-regime-badge'),
      children: [
        RegimeLevelBadge(level: level, dense: true),
        const SizedBox(width: 8),
        if (cautious)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: AppColors.warning.withValues(alpha: 0.5),
              ),
            ),
            child: const Text(
              '신규 진입 유의',
              style: TextStyle(
                color: AppColors.warning,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
      ],
    );
  }
}

// ── 데이터 카드 ───────────────────────────────────────────────────────────────

class BreakoutDataCard extends ConsumerWidget {
  const BreakoutDataCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stateValue = ref.watch(breakoutStateProvider);
    return SectionCard(
      key: const ValueKey('breakout-data-card'),
      title: '돌파 데이터',
      child: AsyncValueView<BreakoutState>(
        value: stateValue,
        onRetry: () {
          ref.invalidate(dongpaPriceDataProvider);
          ref.invalidate(breakoutStateProvider);
        },
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (state) {
          final last = state.rows.isNotEmpty ? state.rows.last : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  StatusChip(
                    label: _signalLabel(last?.signal ?? BreakoutSignal.none),
                    status: _signalChipStatus(
                      last?.signal ?? BreakoutSignal.none,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.lastPriceDate != null
                          ? '${state.lastPriceDate} 종가 기준'
                          : '가격 데이터 없음 — 데이터 섹션에서 갱신하세요',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DsMetricTile(
                      label: '보유 · 유닛',
                      value: '${state.holdingQty}주 · ${state.unitCount}유닛',
                      accent: AppColors.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsMetricTile(
                      label: 'N(변동성)',
                      value: last?.n != null ? last!.n.toStringAsFixed(3) : '-',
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
                      label: '진입 채널 상단',
                      value: last?.channelHigh != null
                          ? '\$${last!.channelHigh.toStringAsFixed(2)}'
                          : '-',
                      accent: AppColors.positive,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsMetricTile(
                      label: '청산 채널 하단',
                      value: last?.exitChannelLow != null
                          ? '\$${last!.exitChannelLow.toStringAsFixed(2)}'
                          : '-',
                      accent: AppColors.negative,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DsMetricTile(
                      label: '평단 · 스톱',
                      value: state.holdingQty > 0
                          ? '\$${state.avgEntryPrice.toStringAsFixed(2)} · \$${state.stopPrice.toStringAsFixed(2)}'
                          : '-',
                      accent: AppColors.warning,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DsMetricTile(
                      label: '누적 손익 · 손절',
                      value:
                          '\$${state.totalRealizedPnl.toStringAsFixed(2)} · ${state.stopLossCount}회',
                      accent: AppColors.textSecondary,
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

// ── 주문 카드 ─────────────────────────────────────────────────────────────────

class BreakoutOrderCard extends ConsumerStatefulWidget {
  const BreakoutOrderCard({super.key, required this.runMode});

  final String runMode;

  @override
  ConsumerState<BreakoutOrderCard> createState() => _BreakoutOrderCardState();
}

class _BreakoutOrderCardState extends ConsumerState<BreakoutOrderCard> {
  bool _submitting = false;
  String? _resultMessage;
  bool _resultIsError = false;

  @override
  Widget build(BuildContext context) {
    // 큰루프 OrderCoordinator를 이 카드가 떠 있는 동안 계속 계산해 둔다
    // (게이팅이 승인 시점에 캐시된 값을 즉시 참조할 수 있도록 — 값 자체는
    // 여기서 쓰지 않는다).
    ref.watch(bigloopCoordinationProvider);
    final stateValue = ref.watch(breakoutStateProvider);
    final isPreviewOnly = widget.runMode == 'preview_only';
    return SectionCard(
      key: const ValueKey('breakout-order-card'),
      title: '돌파 예정 주문',
      child: AsyncValueView<BreakoutState>(
        value: stateValue,
        onRetry: () => ref.invalidate(breakoutStateProvider),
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
                  _BreakoutOrderLineTile(line: lines[i]),
                  if (i < lines.length - 1) const SizedBox(height: 10),
                ],
              const SizedBox(height: 14),
              if (isPreviewOnly)
                Container(
                  key: const ValueKey('breakout-order-preview-blocked'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Text(
                    '돌파매매는 미리보기 전용입니다 — 주문 전송이 차단됩니다. 설정 탭에서 실행 모드를 올린 뒤 사용하세요.',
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
                  key: const ValueKey('breakout-order-result'),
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
              DsButton(
                key: const ValueKey('breakout-order-submit'),
                label: _submitting ? '전송 중' : 'MOC 주문 제출',
                icon: Icons.send_outlined,
                onPressed: (isPreviewOnly || lines.isEmpty || _submitting)
                    ? null
                    : () => _submit(lines),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _submit(List<BreakoutOrderLine> lines) async {
    setState(() {
      _submitting = true;
      _resultMessage = null;
      _resultIsError = false;
    });

    var submittedCount = 0;
    try {
      final repo = await ref.read(
        orderSubmissionRepositoryProvider('breakout_soxl').future,
      );
      final config = await ref.read(activeBrokerConfigStatusProvider.future);
      if (!config.isConfigured) {
        _setResult(
          '${config.brokerId.displayName} 설정이 필요합니다 — 계좌 탭에서 API 키를 등록하세요.',
          isError: true,
        );
        return;
      }
      if (repo == null) {
        _setResult('주문 리포지토리를 사용할 수 없습니다.', isError: true);
        return;
      }
      // SOXL은 NYSE Arca(KIS 코드 AMEX) 상장. 모의 계좌는 NASD로 전송한다
      // (동파 제출 경로와 동일 관례).
      final exchange = config.isMock ? 'NASD' : 'AMEX';
      if (!mounted) return;
      final confirmed = await _confirm(lines);
      if (!confirmed || !mounted) {
        if (mounted) setState(() => _submitting = false);
        return;
      }
      final approvedAt = DateTime.now();
      final blockedMessages = <String>[];
      for (final line in lines) {
        final side = line.orderType.contains('매수') ? 'buy' : 'sell';
        // 큰루프 OrderCoordinator 게이팅(REQ-076) — 추가 안전망일 뿐이다.
        // 계산이 안 되거나 예외/타임아웃이 나면 fail-open으로 기존 제출
        // 로직을 그대로 진행한다.
        final gate = readCoordinationGate(
          ref,
          strategyId: breakoutSoxlStrategyId,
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
          symbol: 'SOXL',
          exchange: exchange,
          side: side,
          qty: qty.toString(),
          price: line.price.toStringAsFixed(2),
          method: 'MOC',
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
        'MOC 주문 전송됨 — $submittedCount건 ($exchange)$suffix',
        isError: false,
      );
      ref.invalidate(breakoutStateProvider);
    } catch (e) {
      final prefix = submittedCount > 0
          ? '$submittedCount건 전송 후 실패: '
          : '주문 실패: ';
      _setResult('$prefix${formatOrderSubmitFailure(e)}', isError: true);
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

  Future<bool> _confirm(List<BreakoutOrderLine> lines) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('breakout-order-confirm-dialog'),
        title: const Text('돌파 MOC 주문 제출'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines) _BreakoutConfirmRow(line: line),
            const SizedBox(height: 8),
            const Text(
              'SOXL MOC(장 마감 동시호가) 주문을 전송합니다.',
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
            key: const ValueKey('breakout-order-confirm-submit'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('MOC 제출'),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

class _BreakoutConfirmRow extends StatelessWidget {
  const _BreakoutConfirmRow({required this.line});

  final BreakoutOrderLine line;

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

class _BreakoutOrderLineTile extends StatelessWidget {
  const _BreakoutOrderLineTile({required this.line});

  final BreakoutOrderLine line;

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
                  'SOXL · ${line.qty}주 · \$${line.price.toStringAsFixed(2)}',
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

// ── 소형 위젯·헬퍼 ────────────────────────────────────────────────────────────

class _ConfigLabel extends StatelessWidget {
  const _ConfigLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: const TextStyle(
        color: AppColors.textSecondary,
        fontSize: 12,
        fontWeight: FontWeight.w800,
      ),
    );
  }
}

class _NumField extends StatelessWidget {
  const _NumField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.validator,
    this.decimal = false,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String> validator;
  final bool decimal;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      key: fieldKey,
      controller: controller,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
      decoration: InputDecoration(labelText: label),
      validator: validator,
    );
  }
}

String _signalLabel(BreakoutSignal signal) => switch (signal) {
  BreakoutSignal.none => '신호 없음',
  BreakoutSignal.entry => '진입 신호',
  BreakoutSignal.pyramid => '피라미딩',
  BreakoutSignal.exitChannel => '채널 청산',
  BreakoutSignal.stopLoss => '2N 손절',
};

ChipStatus _signalChipStatus(BreakoutSignal signal) => switch (signal) {
  BreakoutSignal.none => ChipStatus.neutral,
  BreakoutSignal.entry || BreakoutSignal.pyramid => ChipStatus.ok,
  BreakoutSignal.exitChannel || BreakoutSignal.stopLoss => ChipStatus.warn,
};

String _fmtPercent(double v) {
  final pct = v * 100;
  final s = pct.toStringAsFixed(2);
  return s.endsWith('.00') ? pct.toStringAsFixed(0) : s;
}

String _fmtNum(double v) {
  return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();
}

double? _parsePercent(String raw) {
  final v = double.tryParse(raw.trim());
  if (v == null) return null;
  return v / 100;
}

String? _validatePositiveInt(String? v, String label) {
  final parsed = int.tryParse((v ?? '').trim());
  if (parsed == null || parsed <= 0) return '$label는 양의 정수';
  return null;
}

String? _validatePositiveDouble(String? v, String label) {
  final parsed = double.tryParse((v ?? '').trim());
  if (parsed == null || parsed <= 0) return '$label는 양수';
  return null;
}

String? _validatePercent(String? v, String label) {
  final parsed = double.tryParse((v ?? '').trim());
  if (parsed == null || parsed < 0) return '$label는 0 이상';
  return null;
}
