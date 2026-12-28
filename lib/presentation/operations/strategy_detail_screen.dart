import 'dongpa_close_card.dart';
import 'dongpa_automation_card.dart';
import 'execution_cost_card.dart';
import 'dongpa_rehearsal_card.dart';
import 'dongpa_operating_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/strategy/strategy_settings_store.dart';
import '../../domain/bondief/bond_ief_config.dart';
import '../../domain/bondsgov/bond_sgov_config.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa_v2/dongpa_v2_config.dart';
import '../../domain/gold_gld/gold_gld_config.dart';
import '../../providers/dongpa_provider.dart';
import '../design_system/ds_components.dart';
import '../history/history_audit_tab.dart';
import '../regime/regime_proposal_card.dart';
import '../shell/nav_state.dart';
import '../theme/colors.dart';
import 'bond_ief_card.dart';
import 'bond_sgov_card.dart';
import 'breakout_operation_view.dart';
import 'dongpa_execution_exception_card.dart';
import 'dongpa_live_order_section.dart';
import 'dongpa_tqqq_card.dart';
import 'dongpa_v2_operation_view.dart';
import 'gold_gld_card.dart';
import 'ops_advanced_section.dart';
import 'ops_config_section.dart';
import 'ops_order_section.dart';
import 'ops_strategy_settings_section.dart';
import 'pending_order_cancel_section.dart';
import 'strategy_overview_summaries.dart';

/// Keep details under AppShell's security boundary while removing duplicate chrome.
Future<void> openStrategyDetail(
  BuildContext context,
  WidgetRef ref,
  String strategyId, {
  int initialSegment = 0,
  DongpaDetailPanel? focus,
}) async {
  final detailOpen = ref.read(strategyDetailOpenProvider.notifier);
  if (detailOpen.state) return;
  final navigator = Navigator.of(context);
  detailOpen.state = true;
  final route = MaterialPageRoute<void>(
    builder: (_) => StrategyDetailScreen(
      strategyId: strategyId,
      initialSegment: focus?.segment ?? initialSegment,
      focus: focus,
    ),
  );
  try {
    await navigator.push(route);
    // Restore shell chrome after the reverse transition has removed the route.
    await route.completed;
  } finally {
    // The source may be a temporary alert that disappears while viewing
    // the detail. Restore navigation whenever the owning shell still exists.
    if (detailOpen.mounted) detailOpen.state = false;
  }
}

const List<String> _detailSegments = ['개요', '계획·주문', '모니터링', '설정'];

/// Open the same control used in the full strategy screen without scrolling past other tasks.
enum DongpaDetailPanel {
  ledger(1),
  close(1),
  automation(1),
  rehearsal(1),
  allocation(3);

  const DongpaDetailPanel(this.segment);
  final int segment;

  Widget get card => switch (this) {
    DongpaDetailPanel.ledger => const DongpaOperatingCard(),
    DongpaDetailPanel.close => const DongpaCloseCard(),
    DongpaDetailPanel.automation => const DongpaAutomationCard(),
    DongpaDetailPanel.rehearsal => const DongpaRehearsalCard(),
    DongpaDetailPanel.allocation => const StrategySettingsPanel(),
  };
}

/// 전략 상세 화면(운용 탭 재설계 실행 순서 4번 D단계). 동파 V2는 예외적으로
/// 공통 골격 없이 [DongpaV2OperationView]를 그대로 감싸고, 그 외 3개 전략은
/// 4세그먼트(개요/계획·주문/모니터링/설정) 공통 골격을 공유한다.
class StrategyDetailScreen extends ConsumerStatefulWidget {
  const StrategyDetailScreen({
    super.key,
    required this.strategyId,
    this.initialSegment = 0,
    this.focus,
  }) : assert(initialSegment >= 0 && initialSegment < 4);

  final String strategyId;
  final int initialSegment;
  final DongpaDetailPanel? focus;

  @override
  ConsumerState<StrategyDetailScreen> createState() =>
      _StrategyDetailScreenState();
}

class _StrategyDetailScreenState extends ConsumerState<StrategyDetailScreen> {
  late int _segment = widget.initialSegment;
  late DongpaDetailPanel? _focus = widget.focus;

  @override
  Widget build(BuildContext context) {
    if (widget.strategyId == dongpaV2StrategyId) {
      return Scaffold(
        appBar: AppBar(title: const Text('동파 V2 · Shadow')),
        body: const DongpaV2OperationView(),
      );
    }

    final mode = ref.watch(operationsModeProvider);
    final focus = widget.strategyId == 'dongpa_soxl' ? _focus : null;
    return Scaffold(
      appBar: AppBar(title: Text(strategyLabel(widget.strategyId))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: DsSegmentedTabs(
              items: _detailSegments,
              selectedIndex: _segment,
              onChanged: (i) => setState(() {
                _segment = i;
                _focus = null;
              }),
            ),
          ),
          Expanded(
            child: focus != null
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                    children: [
                      focus.card,
                      TextButton(
                        onPressed: () => setState(() => _focus = null),
                        child: Text('${_detailSegments[_segment]} 전체 보기'),
                      ),
                    ],
                  )
                : switch (_segment) {
                    0 => _segmentList(
                      key: const PageStorageKey('strategy-detail-overview'),
                      children: [
                        buildStrategyOverview(widget.strategyId),
                        FilledButton.icon(
                          onPressed: () => setState(() => _segment = 1),
                          icon: const Icon(Icons.playlist_add_check),
                          label: const Text('계획·주문 확인'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => setState(() => _segment = 2),
                          icon: const Icon(Icons.monitor_heart_outlined),
                          label: const Text('모니터링 열기'),
                        ),
                      ],
                    ),
                    1 => _segmentList(
                      key: const PageStorageKey('strategy-detail-orders'),
                      children: _orderSegmentChildren(widget.strategyId),
                    ),
                    // dongpa_soxl의 모니터링은 HistoryAuditTab을 포함한다.
                    // HistoryAuditTab은 내부에 자체 ListView(IndexedStack)를 갖는
                    // 완결형 서브 화면이라, 다른 세그먼트처럼 _segmentList(외부
                    // ListView) 안에 그대로 얹으면 "unbounded height" 뷰포트 레이아웃
                    // 오류가 난다 — 그래서 이 조합만 두 영역으로 나눈 Column으로
                    // 처리한다. DongpaDataCard는 실데이터(가격 이력 다수 행)일 때
                    // 화면 높이를 넘길 수 있으므로 자체 스크롤이 가능한 Expanded로
                    // 감싼다(고정 높이로 얹으면 오버플로우로 HistoryAuditTab이
                    // 밀려나 보이지 않는다).
                    2 when widget.strategyId == 'dongpa_soxl' => const Column(
                      key: PageStorageKey('strategy-detail-monitoring'),
                      children: [
                        Expanded(
                          flex: 2,
                          child: SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                            child: DongpaDataCard(),
                          ),
                        ),
                        Expanded(flex: 3, child: HistoryAuditTab()),
                      ],
                    ),
                    2 => _segmentList(
                      key: const PageStorageKey('strategy-detail-monitoring'),
                      children: _monitoringSegmentChildren(widget.strategyId),
                    ),
                    _ => _segmentList(
                      key: const PageStorageKey('strategy-detail-settings'),
                      children: _settingsSegmentChildren(
                        widget.strategyId,
                        mode,
                      ),
                    ),
                  },
          ),
        ],
      ),
    );
  }

  static Widget _segmentList({
    required Key key,
    required List<Widget> children,
  }) {
    return ListView.separated(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      itemCount: children.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) => children[index],
    );
  }

  List<Widget> _orderSegmentChildren(String strategyId) {
    return switch (strategyId) {
      'dongpa_soxl' => [
        const OrderPrepCard(),
        const DongpaOperatingCard(),
        const DongpaCloseCard(),
        const DongpaAutomationCard(),
        const ExecutionCostCard(),
        const DongpaRehearsalCard(),
        const DongpaLiveOrderSection(),
        const DongpaExecutionExceptionCard(),
      ],
      'dongpa_tqqq' => [
        _DongpaTqqqOrderSection(),
        const PendingOrderCancelSection(
          symbol: 'TQQQ',
          strategyId: 'dongpa_tqqq',
        ),
      ],
      'breakout_soxl' => [
        _BreakoutOrderSection(),
        const PendingOrderCancelSection(
          symbol: 'SOXL',
          strategyId: 'breakout_soxl',
          ambiguousSymbolNote: '동파도 SOXL을 매매합니다 — 주문번호·수량·가격을 확인하고 취소하세요.',
        ),
      ],
      'bond_sgov' => [
        const BondSgovDividendReminderCard(),
        _BondSgovOrderSection(),
        const PendingOrderCancelSection(
          symbol: 'SGOV',
          strategyId: 'bond_sgov',
        ),
      ],
      'bond_ief' => [
        const BondIefDividendReminderCard(),
        _BondIefOrderSection(),
        const PendingOrderCancelSection(symbol: 'IEF', strategyId: 'bond_ief'),
      ],
      'gold_gld' => [
        // GLD는 무배당이라 분배 리마인더 카드가 없다.
        _GoldGldOrderSection(),
        const PendingOrderCancelSection(symbol: 'GLD', strategyId: 'gold_gld'),
      ],
      _ => const [],
    };
  }

  // dongpa_soxl의 모니터링은 위 build()에서 별도 Column 레이아웃으로 처리한다
  // (HistoryAuditTab이 자체 스크롤을 가진 완결형 서브 화면이기 때문).
  List<Widget> _monitoringSegmentChildren(String strategyId) {
    return switch (strategyId) {
      'dongpa_tqqq' => [const DongpaTqqqSummaryCard()],
      'breakout_soxl' => [const BreakoutDataCard()],
      'bond_sgov' => [const BondSgovSummaryCard()],
      'bond_ief' => [const BondIefSummaryCard()],
      'gold_gld' => [const GoldGldSummaryCard()],
      _ => const [],
    };
  }

  List<Widget> _settingsSegmentChildren(
    String strategyId,
    OperationsMode mode,
  ) {
    return switch (strategyId) {
      'dongpa_soxl' => [
        const RegimeProposalCard(),
        _maybeCollapsed(mode, title: '동파 설정', child: const DongpaConfigCard()),
        _maybeCollapsed(
          mode,
          title: '고급 운용',
          child: const AdvancedOperationsCard(),
        ),
        const StrategySettingsPanel(),
      ],
      'dongpa_tqqq' => [
        const _DongpaTqqqFixedConfigCard(),
        const StrategySettingsPanel(),
      ],
      'breakout_soxl' => [
        _maybeCollapsed(
          mode,
          title: '돌파매매 설정',
          child: const BreakoutConfigCard(),
        ),
        const StrategySettingsPanel(),
      ],
      'bond_sgov' => [
        const _BondSgovFixedConfigCard(),
        const StrategySettingsPanel(),
      ],
      'bond_ief' => [
        const _BondIefFixedConfigCard(),
        const StrategySettingsPanel(),
      ],
      'gold_gld' => [
        const _GoldGldFixedConfigCard(),
        const StrategySettingsPanel(),
      ],
      _ => const [],
    };
  }

  Widget _maybeCollapsed(
    OperationsMode mode, {
    required String title,
    required Widget child,
  }) {
    if (mode == OperationsMode.custom) return child;
    // 고유 PageStorageBucket을 주지 않으면(ops_advanced_section.dart의 내부
    // DsExpandable들과 동일 관례) 펼쳤을 때 이 아래(child, 예: 필드가 많은
    // DongpaConfigCard)의 Scrollable들이 ExpansionTile과 같은 PageStorage
    // 식별자를 공유해 "bool is not a subtype of double" 캐스팅 오류가 난다.
    return PageStorage(
      bucket: PageStorageBucket(),
      child: DsExpandable(
        title: title,
        subtitle: '탭하여 세부 설정 펼치기',
        children: [child],
      ),
    );
  }
}

/// 돌파매매 예정 주문 카드. runMode는 화면이 열려 있는 동안 계속 최신값을
/// 반영해야 하므로 별도 ConsumerWidget으로 감싼다.
class _BreakoutOrderSection extends ConsumerWidget {
  const _BreakoutOrderSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runMode = strategyRunModeOf(
      ref
          .watch(strategyRunStatesProvider)
          .maybeWhen(data: (value) => value, orElse: () => const []),
      'breakout_soxl',
    );
    return BreakoutOrderCard(runMode: runMode);
  }
}

class _BondSgovOrderSection extends ConsumerWidget {
  const _BondSgovOrderSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runMode = strategyRunModeOf(
      ref
          .watch(strategyRunStatesProvider)
          .maybeWhen(data: (value) => value, orElse: () => const []),
      'bond_sgov',
    );
    return BondSgovOrderCard(runMode: runMode);
  }
}

/// bond_sgov는 세부 편집 폼이 없으므로(§0 DEC-2 고정 심볼) 현재
/// [BondSgovConfig.defaultConfig] 필드를 텍스트로만 보여준다 — 과설계 금지.
class _BondSgovFixedConfigCard extends StatelessWidget {
  const _BondSgovFixedConfigCard();

  @override
  Widget build(BuildContext context) {
    const config = BondSgovConfig.defaultConfig;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '채권/현금 전환 설정 (고정값)',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '심볼 ${config.symbol} · 현금 버퍼 ${(config.cashBufferRate * 100).toStringAsFixed(0)}% · '
            '밴드 ±${config.bandShares}주',
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _BondIefOrderSection extends ConsumerWidget {
  const _BondIefOrderSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runMode = strategyRunModeOf(
      ref
          .watch(strategyRunStatesProvider)
          .maybeWhen(data: (value) => value, orElse: () => const []),
      'bond_ief',
    );
    return BondIefOrderCard(runMode: runMode);
  }
}

/// bond_ief는 세부 편집 폼이 없으므로(bond_sgov와 동일 관례) 현재
/// [BondIefConfig.defaultConfig] 필드를 텍스트로만 보여준다 — 과설계 금지.
class _BondIefFixedConfigCard extends StatelessWidget {
  const _BondIefFixedConfigCard();

  @override
  Widget build(BuildContext context) {
    const config = BondIefConfig.defaultConfig;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '중기국채 전환 설정 (고정값)',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '심볼 ${config.symbol} · 현금 버퍼 ${(config.cashBufferRate * 100).toStringAsFixed(0)}% · '
            '밴드 ±${config.bandShares}주',
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _GoldGldOrderSection extends ConsumerWidget {
  const _GoldGldOrderSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runMode = strategyRunModeOf(
      ref
          .watch(strategyRunStatesProvider)
          .maybeWhen(data: (value) => value, orElse: () => const []),
      'gold_gld',
    );
    return GoldGldOrderCard(runMode: runMode);
  }
}

/// gold_gld는 세부 편집 폼이 없으므로(bond_sgov와 동일 관례) 현재
/// [GoldGldConfig.defaultConfig] 필드를 텍스트로만 보여준다 — 과설계 금지.
class _GoldGldFixedConfigCard extends StatelessWidget {
  const _GoldGldFixedConfigCard();

  @override
  Widget build(BuildContext context) {
    const config = GoldGldConfig.defaultConfig;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '금 전환 설정 (고정값)',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '심볼 ${config.symbol} · 현금 버퍼 ${(config.cashBufferRate * 100).toStringAsFixed(0)}% · '
            '밴드 ±${config.bandShares}주',
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _DongpaTqqqOrderSection extends ConsumerWidget {
  const _DongpaTqqqOrderSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runMode = strategyRunModeOf(
      ref
          .watch(strategyRunStatesProvider)
          .maybeWhen(data: (value) => value, orElse: () => const []),
      'dongpa_tqqq',
    );
    return DongpaTqqqOrderCard(runMode: runMode);
  }
}

/// dongpa_tqqq는 dongpa_soxl과 동일한 `DongpaConfig`를 사용한다.
/// 미리보기 모드에서는 [DongpaConfig.defaultConfig]를 읽기 전용으로 표시한다.
class _DongpaTqqqFixedConfigCard extends StatelessWidget {
  const _DongpaTqqqFixedConfigCard();

  @override
  Widget build(BuildContext context) {
    final config = DongpaConfig.defaultConfig;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '동파법 TQQQ 설정 (고정값)',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '분할 ${config.seedSplit}개 · 안전모드 매수 ${(config.safeBuyRate * 100).toStringAsFixed(1)}%/'
            '매도 ${(config.safeSellRate * 100).toStringAsFixed(2)}% · '
            '공격모드 매수 ${(config.aggressiveBuyRate * 100).toStringAsFixed(1)}%/'
            '매도 ${(config.aggressiveSellRate * 100).toStringAsFixed(1)}%',
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
