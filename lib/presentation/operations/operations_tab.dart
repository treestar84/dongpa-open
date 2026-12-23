import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../design_system/ds_components.dart';
import '../macro/official_market_sheet.dart';
import '../shell/nav_state.dart';
import '../widgets/workspace_heading.dart';
import 'market_allocation_screen.dart';
import 'portfolio_header_card.dart';
import 'portfolio_review_sheet.dart';
import 'risk_budget_panel.dart';
import 'strategy_detail_screen.dart';
import 'strategy_list_card.dart';
import 'today_snapshot_card.dart';

/// Human policy decisions and rule-based execution are separate workspaces.
/// The underlying approval and execution components keep their own contracts.
class OperationsTab extends ConsumerStatefulWidget {
  const OperationsTab({super.key});
  @override
  ConsumerState<OperationsTab> createState() => _OperationsTabState();
}

class _OperationsTabState extends ConsumerState<OperationsTab> {
  final _portfolioHeaderKey = GlobalKey();
  bool _navigating = false;

  Future<void> _pushStrategyDetail(String strategyId) async {
    if (_navigating) return;
    _navigating = true;
    try {
      await openStrategyDetail(context, ref, strategyId);
    } finally {
      _navigating = false;
    }
  }

  void _showPlan() {
    final target = _portfolioHeaderKey.currentContext;
    if (target != null) Scrollable.ensureVisible(target);
  }

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(strategyWorkspaceProvider);
    final mode = ref.watch(operationsModeProvider);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: DsSegmentedTabs(
            items: const ['작은루프 · 운용', '큰루프 · 배분'],
            selectedIndex: workspace.index,
            onChanged: (i) =>
                ref.read(strategyWorkspaceProvider.notifier).state =
                    StrategyWorkspace.values[i],
          ),
        ),
        Expanded(
          child: ListView(
            key: PageStorageKey('strategy-workspace-${workspace.name}'),
            padding: const EdgeInsets.only(bottom: 32),
            children: workspace == StrategyWorkspace.loops
                ? [
                    const WorkspaceHeading(
                      title: '작은루프',
                      description: '전략을 선택해 계획과 실행 상태를 확인하세요.',
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                      child: OperationsSafetyBar(
                        onOpenSettings: () =>
                            StatefulNavigationShell.of(context).goBranch(6),
                      ),
                    ),
                    StrategyListCard(onTap: _pushStrategyDetail),
                  ]
                : [
                    const WorkspaceHeading(
                      title: '큰루프',
                      description: '시장 근거를 검토하고 자본 배분을 결정하세요.',
                    ),
                    const Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        MarketAllocationButton(),
                        PortfolioReviewButton(),
                        OfficialMarketButton(),
                      ],
                    ),
                    TodaySnapshotCard(
                      onTapPending: _showPlan,
                      onTapOrders: () =>
                          ref.read(strategyWorkspaceProvider.notifier).state =
                              StrategyWorkspace.loops,
                      onTapSuppressed: _showPlan,
                      onTapDividend: () => _pushStrategyDetail('bond_sgov'),
                      onOpenSettings: () =>
                          StatefulNavigationShell.of(context).goBranch(6),
                    ),
                    KeyedSubtree(
                      key: _portfolioHeaderKey,
                      child: const PortfolioHeaderCard(),
                    ),
                    SwitchListTile(
                      title: const Text('세부 위험 설정'),
                      subtitle: const Text('전략별 위험 예산과 성과 반영'),
                      value: mode == OperationsMode.custom,
                      onChanged: (value) =>
                          ref
                              .read(operationsModeProvider.notifier)
                              .state = value
                          ? OperationsMode.custom
                          : OperationsMode.simple,
                    ),
                    if (mode == OperationsMode.custom)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: RiskBudgetPanel(),
                      ),
                    ListTile(
                      leading: const Icon(Icons.history),
                      title: const Text('결정 이력'),
                      subtitle: const Text('배분 승인과 다이얼 변경 되짚기'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          StatefulNavigationShell.of(context).goBranch(1),
                    ),
                  ],
          ),
        ),
      ],
    );
  }
}
