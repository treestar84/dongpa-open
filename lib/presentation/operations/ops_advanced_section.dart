import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/account_reconciliation_provider.dart';
import '../../data/kis/kis_repository.dart';
import '../../data/kis/mock_submit_history_store.dart';
import '../../data/strategy/strategy_settings_store.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/config/kis_config.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/protections/protection_config.dart';
import '../../providers/broker_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/protection_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../design_system/ds_components.dart';
import '../widgets/section_card.dart';
import 'ops_shared.dart';
import 'ops_strategy_settings_section.dart';
import 'ops_diagnostics_section.dart';
import 'ops_order_section.dart';

class AdvancedOperationsCard extends ConsumerWidget {
  const AdvancedOperationsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedBroker = ref.watch(selectedBrokerProvider);
    final state = ref
        .watch(dongpaStateProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    final priceData = ref
        .watch(dongpaPriceDataProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    final dongpaConfig = ref
        .watch(dongpaConfigProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    // 이 카드 내부(전략 준비도의 KIS readiness, Diagnostics의 KIS mock route
    // policy, Paper/KIS Dry-run, Account Reconciliation)는 KIS API 형태에
    // 결합된 순수 KIS 전용 기능이다. 키움 스펙이 검증되기 전까지는 추측 동작
    // 없이 안내 카드로 대체한다 — kisConfigProvider 등 내부 배선은 KIS 선택
    // 시 리팩터 이전과 100% 동일하게 유지한다.
    if (selectedBroker != BrokerId.kis) {
      return const SectionCard(
        title: '고급 운용',
        child: Text(
          key: ValueKey('advanced-operations-kiwoom-unsupported'),
          '고급 운용(전략 준비도 진단, Paper/KIS Dry-run, 계좌 대사)은 현재 키움에서는 지원되지 않습니다. '
          '한국투자증권(KIS) 계좌로 전환하면 이용할 수 있습니다.',
          style: TextStyle(
            color: AppColors.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
        ),
      );
    }
    final kisConfig = ref
        .watch(kisConfigProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    final accountSnapshot = kisConfig?.isConfigured == true
        ? ref
              .watch(accountSnapshotProvider)
              .maybeWhen(data: (value) => value, orElse: () => null)
        : null;
    final runStates = ref
        .watch(strategyRunStatesProvider)
        .maybeWhen(
          data: (value) => value,
          orElse: () => const <StrategyRunState>[],
        );

    return SectionCard(
      title: '고급 운용',
      child: Column(
        key: const ValueKey('advanced-operations-section'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '전략 · 시뮬레이션 · 대사',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          if (state == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            const _ProtectionLockBadge(),
            _StrategyReadinessPanel(
              state: state,
              priceData: priceData,
              kisConfig: kisConfig,
              runStates: runStates,
            ),
            const SizedBox(height: 14),
            PageStorage(
              bucket: PageStorageBucket(),
              child: const DsExpandable(
                title: 'Protections',
                subtitle: '주문 보호 규칙',
                children: [_ProtectionsPanel()],
              ),
            ),
            const SizedBox(height: 14),
            PageStorage(
              bucket: PageStorageBucket(),
              child: DsExpandable(
                title: '설정',
                subtitle: '배분 · 실행 상태',
                children: const [StrategySettingsPanel()],
              ),
            ),
            const SizedBox(height: 14),
            PageStorage(
              bucket: PageStorageBucket(),
              child: DsExpandable(
                title: '진단',
                subtitle: '수식 정책',
                children: [
                  DiagnosticsParityPanel(
                    state: state,
                    priceData: priceData,
                    kisConfig: kisConfig,
                    accountSnapshot: accountSnapshot,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            PageStorage(
              bucket: PageStorageBucket(),
              child: DsExpandable(
                title: '리플레이',
                subtitle: '시뮬레이션',
                children: [
                  ReplaySimulationPanel(state: state, config: dongpaConfig),
                ],
              ),
            ),
            const SizedBox(height: 14),
            PageStorage(
              bucket: PageStorageBucket(),
              child: DsExpandable(
                title: '드라이런',
                subtitle: '페이퍼 · KIS',
                children: [
                  _PaperKisDryRunPanel(state: state, kisConfig: kisConfig),
                ],
              ),
            ),
            const SizedBox(height: 14),
            PageStorage(
              bucket: PageStorageBucket(),
              child: DsExpandable(
                title: '대사',
                subtitle: '계좌',
                children: [
                  _ReconciliationPanel(
                    state: state,
                    accountSnapshot: accountSnapshot,
                    kisConfigured: kisConfig?.isConfigured == true,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 발동 중인 Protection 잠금이 있으면 주문 섹션 상단에 사유 배지를 띄운다.
/// 잠금이 없거나 가드가 전부 비활성이면 아무 것도 렌더하지 않는다(기본 off).
class _ProtectionLockBadge extends ConsumerWidget {
  const _ProtectionLockBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lock = ref
        .watch(activeProtectionLockProvider)
        .maybeWhen(data: (v) => v, orElse: () => null);
    if (lock == null) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('protection-lock-badge'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.statusError.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.statusError.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.block, size: 18, color: AppColors.statusError),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '신규 매수 차단 중',
                  style: TextStyle(
                    color: AppColors.statusError,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (lock.reason != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    lock.reason!,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Protections 5종 enable 토글 + 핵심 파라미터 편집 패널. 저장 전까지는
/// 로컬 draft만 바꾸고, 저장 시 broker-scoped 파일에 영속한다. 기본값은 전
/// 가드 비활성이라 저장하지 않는 한 기존 동작과 100% 동일하다.
class _ProtectionsPanel extends ConsumerStatefulWidget {
  const _ProtectionsPanel();

  @override
  ConsumerState<_ProtectionsPanel> createState() => _ProtectionsPanelState();
}

class _ProtectionsPanelState extends ConsumerState<_ProtectionsPanel> {
  ProtectionSettings? _draft;
  bool _saving = false;
  bool _dirty = false;

  ProtectionSettings _current(ProtectionSettings loaded) => _draft ?? loaded;

  void _update(ProtectionSettings next) {
    setState(() {
      _draft = next;
      _dirty = true;
    });
  }

  Future<void> _save() async {
    final draft = _draft;
    if (draft == null) return;
    setState(() => _saving = true);
    try {
      await ref.read(protectionSettingsStoreProvider).save(draft);
      ref.invalidate(protectionSettingsProvider);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _dirty = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Protections 설정이 저장되었습니다'),
          backgroundColor: AppColors.statusOk,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('저장 실패: $e'),
          backgroundColor: AppColors.statusError,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsValue = ref.watch(protectionSettingsProvider);
    return settingsValue.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Text(
        'Protections 설정을 불러오지 못했습니다: $e',
        style: const TextStyle(color: AppColors.statusError, fontSize: 12),
      ),
      data: (loaded) {
        final s = _current(loaded);
        return Column(
          key: const ValueKey('protections-panel'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ProtectionGuardTile(
              guardKey: 'stoploss-guard',
              title: '손절 가드',
              enabled: s.stoplossGuardEnabled,
              onToggle: (v) => _update(s.copyWith(stoplossGuardEnabled: v)),
              paramLabel: '손절 한도',
              paramValue: '${s.stoplossGuardTradeLimit}회',
              onDec: s.stoplossGuardTradeLimit > 1
                  ? () => _update(
                      s.copyWith(
                        stoplossGuardTradeLimit: s.stoplossGuardTradeLimit - 1,
                      ),
                    )
                  : null,
              onInc: () => _update(
                s.copyWith(
                  stoplossGuardTradeLimit: s.stoplossGuardTradeLimit + 1,
                ),
              ),
            ),
            _ProtectionGuardTile(
              guardKey: 'max-drawdown-guard',
              title: '최대 낙폭 가드',
              enabled: s.maxDrawdownGuardEnabled,
              onToggle: (v) => _update(s.copyWith(maxDrawdownGuardEnabled: v)),
              paramLabel: '낙폭 기준',
              paramValue:
                  '${(s.maxDrawdownGuardMaxDrawdownRate * 100).round()}%',
              onDec: s.maxDrawdownGuardMaxDrawdownRate > 0.05
                  ? () => _update(
                      s.copyWith(
                        maxDrawdownGuardMaxDrawdownRate:
                            s.maxDrawdownGuardMaxDrawdownRate - 0.05,
                      ),
                    )
                  : null,
              onInc: s.maxDrawdownGuardMaxDrawdownRate < 0.95
                  ? () => _update(
                      s.copyWith(
                        maxDrawdownGuardMaxDrawdownRate:
                            s.maxDrawdownGuardMaxDrawdownRate + 0.05,
                      ),
                    )
                  : null,
            ),
            _ProtectionGuardTile(
              guardKey: 'cooldown-period',
              title: '쿨다운',
              enabled: s.cooldownPeriodEnabled,
              onToggle: (v) => _update(s.copyWith(cooldownPeriodEnabled: v)),
              paramLabel: '쿨다운 기간',
              paramValue: '${s.cooldownPeriodDays}일',
              onDec: s.cooldownPeriodDays > 1
                  ? () => _update(
                      s.copyWith(cooldownPeriodDays: s.cooldownPeriodDays - 1),
                    )
                  : null,
              onInc: () => _update(
                s.copyWith(cooldownPeriodDays: s.cooldownPeriodDays + 1),
              ),
            ),
            _ProtectionGuardTile(
              guardKey: 'exposure-gate',
              title: '노출 게이트',
              enabled: s.exposureGateEnabled,
              onToggle: (v) => _update(s.copyWith(exposureGateEnabled: v)),
              paramLabel: '노출 상한',
              paramValue: '${(s.exposureGateMaxExposureRate * 100).round()}%',
              onDec: s.exposureGateMaxExposureRate > 0.1
                  ? () => _update(
                      s.copyWith(
                        exposureGateMaxExposureRate:
                            s.exposureGateMaxExposureRate - 0.05,
                      ),
                    )
                  : null,
              onInc: s.exposureGateMaxExposureRate < 1.0
                  ? () => _update(
                      s.copyWith(
                        exposureGateMaxExposureRate:
                            s.exposureGateMaxExposureRate + 0.05,
                      ),
                    )
                  : null,
            ),
            if (s.exposureGateEnabled && s.exposureGateAllowOverride)
              SwitchListTile(
                key: const ValueKey('protection-toggle-exposure-override'),
                contentPadding: const EdgeInsets.only(left: 4),
                value: s.exposureOverrideActive,
                activeThumbColor: AppColors.accent,
                title: const Text(
                  '노출 한도 초과 허용',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: const Text(
                  '켜면 노출 상한을 넘어도 신규 매수를 통과시킵니다',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
                onChanged: (v) =>
                    _update(s.copyWith(exposureOverrideActive: v)),
              ),
            // 정체 차단기: 준비 중(제출 실패 이력이 기록되면 활성화). 발동
            // 불가한 가짜 보호를 활성 토글로 노출하지 않는다.
            _ProtectionComingSoonTile(
              guardKey: 'stagnation-breaker',
              title: '정체 차단기',
              note: '준비 중 — 제출 실패 이력이 기록되면 활성화됩니다',
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              key: const ValueKey('protections-save'),
              onPressed: (_saving || !_dirty) ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: const RoundedRectangleBorder(),
              ),
              child: Text(_saving ? '저장 중' : 'Protections 저장'),
            ),
          ],
        );
      },
    );
  }
}

class _ProtectionGuardTile extends StatelessWidget {
  const _ProtectionGuardTile({
    required this.guardKey,
    required this.title,
    required this.enabled,
    required this.onToggle,
    required this.paramLabel,
    required this.paramValue,
    required this.onDec,
    required this.onInc,
  });

  final String guardKey;
  final String title;
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final String paramLabel;
  final String paramValue;
  final VoidCallback? onDec;
  final VoidCallback? onInc;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: ValueKey('protection-toggle-$guardKey'),
          contentPadding: EdgeInsets.zero,
          value: enabled,
          activeThumbColor: AppColors.accent,
          title: Text(
            title,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          onChanged: onToggle,
        ),
        if (enabled)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    paramLabel,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('protection-dec-$guardKey'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onDec,
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                  color: AppColors.textSecondary,
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    paramValue,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('protection-inc-$guardKey'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onInc,
                  icon: const Icon(Icons.add_circle_outline, size: 20),
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 아직 활성화할 수 없는(데이터 소스 미비) 가드를 '준비 중'으로 비활성 노출하는
/// 타일. 토글은 항상 off·비활성이라 발동 불가한 가짜 보호를 켤 수 없다.
class _ProtectionComingSoonTile extends StatelessWidget {
  const _ProtectionComingSoonTile({
    required this.guardKey,
    required this.title,
    required this.note,
  });

  final String guardKey;
  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: ValueKey('protection-toggle-$guardKey'),
      contentPadding: EdgeInsets.zero,
      value: false,
      onChanged: null,
      activeThumbColor: AppColors.accent,
      title: Text(
        title,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        note,
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
      ),
    );
  }
}

class _StrategyReadinessPanel extends StatelessWidget {
  const _StrategyReadinessPanel({
    required this.state,
    required this.priceData,
    required this.kisConfig,
    required this.runStates,
  });

  final DongpaState state;
  final DongpaPriceData? priceData;
  final KisConfig? kisConfig;
  final List<StrategyRunState> runStates;

  @override
  Widget build(BuildContext context) {
    final pricesReady = priceData != null && priceData!.prices.isNotEmpty;
    final rsiReady = priceData != null && priceData!.rsiPrices.isNotEmpty;
    final tqqqReady =
        priceData != null &&
        (priceData!.symbolPrices['TQQQ']?.isNotEmpty ?? false);
    final hasOrders = state.orderLines.isNotEmpty;
    final kisReady = kisConfig?.isConfigured == true;
    final runState = operationsDongpaRunState(runStates);
    final isOperating = runState.mode == 'operating';

    return AdvancedPanel(
      title: '전략 준비도',
      child: Column(
        children: [
          _DongpaOperationOnStrip(
            isOperating: isOperating,
            orderCount: state.orderLines.length,
            lastPriceDate: state.lastPriceDate,
          ),
          const SizedBox(height: 8),
          _ReadinessRow(
            label: '동파 SOXL',
            ready: state.records.isNotEmpty && pricesReady && rsiReady,
            detail:
                '운용 원장 ${state.records.length}행 · 가격 ${state.lastPriceDate ?? '-'} · 모드 ${state.currentMode}',
          ),
          const SizedBox(height: 8),
          _ReadinessRow(
            label: '심볼 준비도',
            ready: pricesReady && rsiReady && tqqqReady,
            detail:
                'SOXL ${priceData?.prices.length ?? 0} · TQQQ ${priceData?.symbolPrices['TQQQ']?.length ?? 0} · QQQ RSI ${priceData?.rsiPrices.length ?? 0}',
          ),
          const SizedBox(height: 8),
          _ReadinessRow(
            label: '주문 게이트',
            ready: hasOrders && kisReady,
            detail: hasOrders
                ? '${state.orderLines.length}개 주문 후보 · KIS ${kisReady ? '설정됨' : '미설정'}'
                : '오늘 생성된 주문 후보가 없습니다',
          ),
          const SizedBox(height: 8),
          _ReadinessRow(
            label: 'Formula audit',
            ready: state.weekModes.isNotEmpty && state.records.isNotEmpty,
            detail:
                '주간 모드 ${state.weekModes.length}개 · 마지막 거래일 ${state.lastPriceDate ?? '-'}',
          ),
        ],
      ),
    );
  }
}

class _DongpaOperationOnStrip extends StatelessWidget {
  const _DongpaOperationOnStrip({
    required this.isOperating,
    required this.orderCount,
    required this.lastPriceDate,
  });

  final bool isOperating;
  final int orderCount;
  final String? lastPriceDate;

  @override
  Widget build(BuildContext context) {
    final color = isOperating ? AppColors.statusOk : AppColors.warning;
    return Container(
      key: const ValueKey('operations-dongpa-operation-on-strip'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.36)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              isOperating ? 'ON' : 'OFF',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isOperating
                  ? '동파법 운용중 · 기준일 ${lastPriceDate ?? '-'} · 주문 후보 $orderCount개'
                  : '동파법 운용 대기 · 시작 후 Today 산출과 알림을 다시 갱신합니다',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PaperKisDryRunPanel extends ConsumerStatefulWidget {
  const _PaperKisDryRunPanel({required this.state, required this.kisConfig});

  final DongpaState state;
  final KisConfig? kisConfig;

  @override
  ConsumerState<_PaperKisDryRunPanel> createState() =>
      _PaperKisDryRunPanelState();
}

class _PaperKisDryRunPanelState extends ConsumerState<_PaperKisDryRunPanel> {
  List<KisMockSubmitHistoryEntry> _logs = const [];
  bool _loadingLogs = true;
  String? _lastValidationMessage;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_loadLogs);
  }

  Future<void> _loadLogs() async {
    try {
      final logs = await ref.read(kisMockSubmitHistoryStoreProvider).load();
      if (!mounted) return;
      setState(() {
        _logs = logs;
        _loadingLogs = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _lastValidationMessage = 'Paper 실행 기록 로드 실패: $e';
        _loadingLogs = false;
      });
    }
  }

  DongpaOrderLine? get _firstCandidate =>
      widget.state.orderLines.isEmpty ? null : widget.state.orderLines.first;

  KisOrderRequestPreview? get _firstPreview {
    final line = _firstCandidate;
    if (line == null) return null;
    return _buildPreview(line);
  }

  KisOrderRequestPreview _buildPreview(DongpaOrderLine line) {
    return buildKisOrderRequestPreview(
      config: widget.kisConfig,
      symbol: 'SOXL',
      exchange: 'NASD',
      side: orderPrepSubmitSide(line.orderType),
      qty: line.qty.toString(),
      price: line.brokerPrice,
      method: line.isMarketOnClose ? 'MOC' : 'LOC',
    );
  }

  Future<void> _runMockSubmit() async {
    final line = _firstCandidate;
    final preview = _firstPreview;
    if (line == null || preview == null) {
      setState(() => _lastValidationMessage = 'Paper 실행 후보가 없습니다');
      return;
    }
    if (!preview.isValid) {
      setState(() {
        _lastValidationMessage = preview.validationErrors.join(' · ');
      });
      return;
    }
    final entry = KisMockSubmitHistoryEntry(
      orderNo: 'PAPER-${(_logs.length + 1).toString().padLeft(3, '0')}',
      sourceDate: line.sourceDate,
      summary:
          '${orderTypeLabel(line.orderType)} SOXL ${formatDongpaUnit(line)} × ${line.qty}주',
      trId: preview.trId,
      environment: preview.environment,
      createdAt: DateTime.now(),
    );
    try {
      final updated = await ref
          .read(kisMockSubmitHistoryStoreProvider)
          .append(entry);
      if (!mounted) return;
      setState(() {
        _lastValidationMessage = null;
        _logs = updated;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _lastValidationMessage = 'Paper 실행 기록 저장 실패: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final kisReady = widget.kisConfig?.isConfigured == true;
    final isMock = widget.kisConfig?.isMock == true;
    final firstPreview = _firstPreview;
    return AdvancedPanel(
      title: '페이퍼 · KIS 드라이런',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.state.orderLines.isEmpty)
            const Text(
              'Paper 실행 후보가 없습니다',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          else
            Text(
              '전체 ${widget.state.orderLines.length}개 주문 후보 표시',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          const SizedBox(height: 6),
          for (final line in widget.state.orderLines)
            _DryRunOrderRow(line: line),
          const Divider(height: 18, color: AppColors.border),
          _ReadinessRow(
            label: 'KIS 모의 Dry-run',
            ready: kisReady && isMock && widget.state.orderLines.isNotEmpty,
            detail: !kisReady
                ? 'KIS 설정 필요'
                : !isMock
                ? '현재 실전 환경이므로 모의 제출 비활성'
                : '모의 환경에서 주문 request shaping 가능',
          ),
          const SizedBox(height: 10),
          if (firstPreview != null)
            _KisRequestPreviewCard(preview: firstPreview)
          else
            const _KisPreviewEmptyCard(),
          if (firstPreview != null && firstPreview.validationErrors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                firstPreview.validationErrors.join(' · '),
                style: const TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ),
          if (_lastValidationMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _lastValidationMessage!,
                style: const TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('paper-kis-mock-submit'),
            onPressed: firstPreview?.isValid == true && !_loadingLogs
                ? _runMockSubmit
                : null,
            icon: const Icon(Icons.receipt_long_outlined, size: 18),
            label: const Text('Mock submit 기록'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.accentLight,
              side: const BorderSide(color: AppColors.border),
            ),
          ),
          if (_loadingLogs) ...[
            const SizedBox(height: 10),
            const Center(child: CircularProgressIndicator()),
          ] else if (_logs.isNotEmpty) ...[
            const SizedBox(height: 10),
            _PaperDryRunLogList(logs: _logs),
          ],
        ],
      ),
    );
  }
}

class _KisRequestPreviewCard extends StatelessWidget {
  const _KisRequestPreviewCard({required this.preview});

  final KisOrderRequestPreview preview;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('paper-kis-request-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'KIS 요청 미리보기',
            style: TextStyle(
              color: AppColors.accentLight,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          AdvancedMetricRow('Endpoint', preview.endpoint),
          AdvancedMetricRow('TR_ID', preview.trId),
          AdvancedMetricRow('환경', preview.environment),
          AdvancedMetricRow('CANO', '${preview.requestBody['CANO']}'),
          AdvancedMetricRow('ACNT', '${preview.requestBody['ACNT_PRDT_CD']}'),
          AdvancedMetricRow('PDNO', '${preview.requestBody['PDNO']}'),
          AdvancedMetricRow('EXCG', '${preview.requestBody['OVRS_EXCG_CD']}'),
          AdvancedMetricRow('QTY', '${preview.requestBody['ORD_QTY']}'),
          AdvancedMetricRow('PRICE', '${preview.requestBody['OVRS_ORD_UNPR']}'),
          AdvancedMetricRow('ORD_DVSN', '${preview.requestBody['ORD_DVSN']}'),
        ],
      ),
    );
  }
}

class _KisPreviewEmptyCard extends StatelessWidget {
  const _KisPreviewEmptyCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('paper-kis-request-preview-empty'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: const Text(
        'KIS 요청 미리보기를 만들 후보가 없습니다',
        style: TextStyle(color: AppColors.textMuted, fontSize: 12),
      ),
    );
  }
}

class _PaperDryRunLogList extends StatelessWidget {
  const _PaperDryRunLogList({required this.logs});

  final List<KisMockSubmitHistoryEntry> logs;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('paper-kis-session-log'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.statusOk.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.statusOk.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '페이퍼 실행 로그',
            style: TextStyle(
              color: AppColors.statusOk,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '전체 ${logs.length}개 페이퍼 실행 로그 표시',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          for (final log in logs)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${log.orderNo} · ${log.summary} · ${log.trId} · ${log.environment} · ${log.sourceDate}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReconciliationPanel extends ConsumerWidget {
  const _ReconciliationPanel({
    required this.state,
    required this.accountSnapshot,
    required this.kisConfigured,
  });

  final DongpaState state;
  final AccountSnapshot? accountSnapshot;
  final bool kisConfigured;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reconciliation = ref.watch(dongpaAccountReconciliationViewProvider);

    return AdvancedPanel(
      title: '계좌 대사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!kisConfigured)
            const Text(
              'KIS 설정 후 계좌 대사를 실행할 수 있습니다',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          else if (accountSnapshot == null)
            const Text(
              '계좌 스냅샷을 아직 가져오지 못했습니다',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          else if (reconciliation == null)
            const Text('실제 회차·잔액을 먼저 확인하세요. 시뮬레이션은 실계좌 대사 대상이 아닙니다')
          else ...[
            _ReadinessRow(
              label: 'SOXL 수량 대사',
              ready: reconciliation.holdingQtyMatched,
              detail:
                  '로컬 ${reconciliation.localHoldingQty}주 · 계좌 ${reconciliation.accountHoldingQty}주 · 차이 ${reconciliation.holdingQtyDiff}',
            ),
            const SizedBox(height: 8),
            _ReadinessRow(
              label: '미체결 주문 대사',
              ready: reconciliation.pendingOrdersMatched,
              detail:
                  '로컬 ${reconciliation.localOrderCount}개 · 계좌 ${reconciliation.accountPendingOrderCount}개 · 매칭 ${reconciliation.matchedOrderCount}개',
            ),
            const SizedBox(height: 8),
            _ReadinessRow(
              label: '자산 비교',
              ready: true,
              detail: '전략 자산과 계좌 전체자산을 직접 비교하지 않습니다',
            ),
            const SizedBox(height: 8),
            AdvancedMetricRow('실제 원장 기준일', reconciliation.basisAsOf ?? '-'),
            if (accountSnapshot!.errors.isNotEmpty)
              Text(
                '계좌 조회 경고 ${accountSnapshot!.errors.length}건',
                style: const TextStyle(color: AppColors.warning, fontSize: 12),
              ),
          ],
        ],
      ),
    );
  }
}

class _ReadinessRow extends StatelessWidget {
  const _ReadinessRow({
    required this.label,
    required this.ready,
    required this.detail,
  });

  final String label;
  final bool ready;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final color = ready ? AppColors.statusOk : AppColors.warning;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          ready ? Icons.check_circle_outline : Icons.info_outline,
          size: 18,
          color: color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                detail,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DryRunOrderRow extends StatelessWidget {
  const _DryRunOrderRow({required this.line});

  final DongpaOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType.startsWith('BUY');
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 72,
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              orderTypeLabel(line.orderType),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'SOXL ${formatDongpaUnit(line)} × ${line.qty}주',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            line.sourceDate,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
