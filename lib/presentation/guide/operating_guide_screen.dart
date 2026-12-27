import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../account/account_tab.dart';
import '../history/broker_observation_card.dart';
import '../history/order_lifecycle_card.dart';
import '../operations/strategy_detail_screen.dart';
import '../settings/settings_tab.dart';
import '../shell/app_drawer.dart';
import '../shell/nav_state.dart';
import '../theme/colors.dart';
import '../widgets/korean_text.dart';
import '../today/today_execution_status.dart';
import '../today/today_tab.dart' show refreshTodayData;
import 'easy_start_guide.dart';
import 'operating_guide_steps.dart';

class OperatingGuideScreen extends ConsumerStatefulWidget {
  const OperatingGuideScreen({super.key});

  @override
  ConsumerState<OperatingGuideScreen> createState() =>
      _OperatingGuideScreenState();
}

class _OperatingGuideScreenState extends ConsumerState<OperatingGuideScreen> {
  bool _opening = false;

  void _select(GuideStep step) {
    final progress = ref.read(operatingGuideProgressProvider.notifier);
    progress.state = progress.state.at(step);
  }

  void _selectIntro(EasyGuideStep page) {
    final progress = ref.read(operatingGuideProgressProvider.notifier);
    progress.state = progress.state.atIntro(page);
  }

  Future<void> _contents() async {
    final current = ref.read(operatingGuideProgressProvider).step;
    final chosen = await Navigator.of(context).push<GuideStep>(
      MaterialPageRoute(builder: (_) => _GuideContents(current: current)),
    );
    if (mounted && chosen != null) _select(chosen);
  }

  Future<void> _open(GuideTarget target) async {
    if (_opening) return;
    _opening = true;
    try {
      Future<void> strategy(DongpaDetailPanel panel) =>
          openStrategyDetail(context, ref, 'dongpa_soxl', focus: panel);
      Future<void> show(Widget body) => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(
              leading: const BackButton(),
              title: Text(target.path.split(' › ').last),
              actions: [
                if (target == GuideTarget.connection)
                  Builder(
                    builder: (ctx) => IconButton(
                      tooltip: '증권사 선택',
                      onPressed: () => Scaffold.of(ctx).openDrawer(),
                      icon: const Icon(Icons.account_balance_outlined),
                    ),
                  ),
              ],
            ),
            drawer: target == GuideTarget.connection
                ? const AppDrawer(currentIndex: 6)
                : null,
            body: SafeArea(child: body),
          ),
        ),
      );

      await switch (target) {
        GuideTarget.rehearsal => strategy(DongpaDetailPanel.rehearsal),
        GuideTarget.allocation => strategy(DongpaDetailPanel.allocation),
        GuideTarget.ledger => strategy(DongpaDetailPanel.ledger),
        GuideTarget.automation => strategy(DongpaDetailPanel.automation),
        GuideTarget.close => strategy(DongpaDetailPanel.close),
        GuideTarget.connection => show(const SettingsTab.connection()),
        GuideTarget.balance => show(
          const AccountTab(guideSection: AccountSection.summary),
        ),
        GuideTarget.orders => show(
          const AccountTab(guideSection: AccountSection.orders),
        ),
        GuideTarget.notifications => show(
          ListView(
            children: const [
              NotificationSettingsSection(initiallyExpanded: true),
            ],
          ),
        ),
        GuideTarget.backup => show(
          ListView(children: const [BackupSection(initiallyExpanded: true)]),
        ),
        GuideTarget.today => show(
          ListView(
            children: [
              TodayExecutionStatus(onRefresh: () => refreshTodayData(ref)),
            ],
          ),
        ),
        GuideTarget.audit => show(
          ListView(
            children: const [
              OrderLifecycleCard(showEmpty: true),
              BrokerObservationCard(),
            ],
          ),
        ),
      };
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = ref.watch(operatingGuideProgressProvider);
    final step = progress.step;
    final String title;
    final Widget reader;
    if (progress.showsIntro) {
      title = '처음 사용법';
      final page = progress.intro ?? EasyGuideStep.today;
      reader = EasyStartGuide(
        key: ValueKey(page),
        page: page,
        onOpen: () => _open(page.target),
        detailsLabel: step == null ? '설정·운용 가이드' : '읽던 가이드로',
        onDetails: step == null ? _contents : () => _select(step),
        onPrevious: page == EasyGuideStep.today
            ? null
            : () => _selectIntro(EasyGuideStep.values[page.index - 1]),
        onNext: () {
          if (page == EasyGuideStep.balance) {
            ref.read(operatingGuideProgressProvider.notifier).state = progress
                .finishIntro();
            context.go('/today');
          } else {
            _selectIntro(EasyGuideStep.values[page.index + 1]);
          }
        },
      );
    } else if (step != null) {
      title = '운용 가이드';
      reader = _GuideReader(
        key: ValueKey(step),
        step: step,
        onOpen: () => _open(step.target),
        onIntro: () => _selectIntro(EasyGuideStep.today),
        previous: step.index == 0
            ? null
            : () => _select(GuideStep.values[step.index - 1]),
        next: () {
          if (step == GuideStep.values.last) {
            ref.read(operatingGuideProgressProvider.notifier).state =
                const GuideProgress(finished: true);
          } else {
            _select(GuideStep.values[step.index + 1]);
          }
        },
      );
    } else {
      title = '일상 운용 순서';
      reader = _DailyRoutine(
        onStep: _select,
        onIntro: () => _selectIntro(EasyGuideStep.today),
        onDetails: _contents,
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: FittedBox(fit: BoxFit.scaleDown, child: Text(title)),
        actions: [
          if (!progress.showsIntro && progress.finished && step != null)
            IconButton(
              tooltip: '일상 운용 순서로 돌아가기',
              icon: const Icon(Icons.checklist_outlined),
              onPressed: () =>
                  ref.read(operatingGuideProgressProvider.notifier).state =
                      const GuideProgress(finished: true),
            ),
          if (!progress.showsIntro && step != null)
            TextButton.icon(
              onPressed: _contents,
              icon: const Icon(Icons.list_alt),
              label: const Text('목차'),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: reader,
          ),
        ),
      ),
    );
  }
}

class _GuideReader extends StatelessWidget {
  const _GuideReader({
    super.key,
    required this.step,
    required this.previous,
    required this.next,
    required this.onOpen,
    required this.onIntro,
  });
  final GuideStep step;
  final VoidCallback? previous;
  final VoidCallback next, onOpen, onIntro;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = GuideStep.values.length;
    final position = step.index + 1;
    final body = theme.textTheme.bodyLarge?.copyWith(height: 1.55);
    return ListView(
      // A new step starts at its heading, including after a long step at large text sizes.
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.start,
          children: [
            Text(
              '${step.phase.label}  ·  $position / $count단계',
              style: theme.textTheme.labelLarge,
            ),
            TextButton(onPressed: onIntro, child: const Text('처음 사용법 보기')),
          ],
        ),
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: position / count,
          color: theme.colorScheme.primary,
          backgroundColor: AppColors.surfaceVariant,
          semanticsLabel: '가이드 진행 위치, $count단계 중 $position단계',
        ),
        const SizedBox(height: 24),
        Semantics(
          header: true,
          child: KoreanText(step.title, style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: 14),
        Text(step.instruction, style: body),
        const SizedBox(height: 18),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('확인할 점', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(step.check, style: body),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(step.target.path, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          key: const ValueKey('guide-open-target'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: onOpen,
          icon: const Icon(Icons.open_in_new_outlined, size: 19),
          label: Text(step.target.action),
        ),
        const SizedBox(height: 24),
        OverflowBar(
          alignment: previous == null
              ? MainAxisAlignment.end
              : MainAxisAlignment.spaceBetween,
          spacing: 12,
          overflowSpacing: 6,
          children: [
            if (previous != null)
              TextButton(onPressed: previous, child: const Text('이전 단계')),
            FilledButton(
              key: const ValueKey('guide-next'),
              style: FilledButton.styleFrom(minimumSize: const Size(96, 48)),
              onPressed: next,
              child: Text(step == GuideStep.values.last ? '안내 마치기' : '다음 단계'),
            ),
          ],
        ),
        if (step == GuideStep.values.first) ...[
          const SizedBox(height: 8),
          Text(
            '목차에서 장중 점검이나 마감으로 바로 갈 수 있습니다. 읽던 단계는 저장됩니다.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _GuideContents extends StatelessWidget {
  const _GuideContents({required this.current});
  final GuideStep? current;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('가이드 목차')),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          for (final phase in GuidePhase.values) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
              child: Semantics(
                header: true,
                child: Text(
                  phase.label,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            for (final step in GuideStep.values.where((s) => s.phase == phase))
              ListTile(
                key: ValueKey('guide-index-${step.name}'),
                leading: Text('${step.index + 1}'),
                title: KoreanText(step.title),
                selected: current == step,
                subtitle: current == step ? const Text('읽던 단계') : null,
                onTap: () => Navigator.of(context).pop(step),
              ),
          ],
        ],
      ),
    ),
  );
}

class _DailyRoutine extends StatelessWidget {
  const _DailyRoutine({
    required this.onStep,
    required this.onIntro,
    required this.onDetails,
  });
  final ValueChanged<GuideStep> onStep;
  final VoidCallback onIntro, onDetails;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
    children: [
      for (final (timing, step) in const [
        ('장 시작 전', GuideStep.freshness),
        ('주문 후', GuideStep.fills),
        ('장 마감 후', GuideStep.settle),
      ])
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(timing),
          subtitle: KoreanText(step.title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => onStep(step),
        ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('필요할 때 더 보기'),
        children: [
          for (final step in const [
            GuideStep.plan,
            GuideStep.unknown,
            GuideStep.adjust,
            GuideStep.maintain,
          ])
            ListTile(
              title: KoreanText(step.title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => onStep(step),
            ),
        ],
      ),
      const SizedBox(height: 16),
      OutlinedButton(onPressed: onDetails, child: const Text('설정·운용 가이드')),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: onIntro,
          child: const Text('처음 사용법 다시 보기'),
        ),
      ),
    ],
  );
}
