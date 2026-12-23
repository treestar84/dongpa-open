import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/indicators/indicator_usage.dart';
import '../design_system/ds_components.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/korean_text.dart';

enum SignalViewMode { heatmap, list }

enum SignalCondition { other, attention, missing }

/// View preference only, kept separately for macro and symbol during the app
/// session. Refreshing prices never changes it or writes a trading setting.
final signalViewModeProvider = StateProvider.family<SignalViewMode, String>(
  (ref, viewId) => SignalViewMode.list,
);

/// Shared browsing grammar for stock and macro indicators. No financial score
/// is calculated here; starter items are a reading order, not recommendations.
class SignalExplorer<T> extends ConsumerStatefulWidget {
  const SignalExplorer({
    super.key,
    required this.items,
    required this.usageOf,
    required this.codeOf,
    required this.isStarter,
    required this.conditionOf,
    required this.itemBuilder,
    required this.header,
    required this.readingOrder,
    required this.viewId,
  });
  final List<T> items;
  final IndicatorUsage Function(T) usageOf;
  final String Function(T) codeOf;
  final bool Function(T) isStarter;
  final SignalCondition Function(T) conditionOf;
  final Widget Function(T, SignalViewMode) itemBuilder;
  final List<Widget> header;
  final String readingOrder;
  final String viewId;

  @override
  ConsumerState<SignalExplorer<T>> createState() => _SignalExplorerState<T>();
}

class _SignalExplorerState<T> extends ConsumerState<SignalExplorer<T>> {
  bool _all = false;
  String _group = '전체';
  final _search = TextEditingController();
  final _guideBucket = PageStorageBucket();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(signalViewModeProvider(widget.viewId));
    final query = _search.text.trim().toLowerCase();
    final groups = {
      '전체',
      '주의·위험',
      '미확인',
      ...widget.items.map((s) => widget.usageOf(s).group),
    };
    final counts = {
      for (final filter in [SignalCondition.attention, SignalCondition.missing])
        filter: widget.items
            .where((s) => widget.conditionOf(s) == filter)
            .length,
    };
    String groupLabel(String group) => switch (group) {
      '주의·위험' => '주의·위험 ${counts[SignalCondition.attention]}',
      '미확인' => '미확인 ${counts[SignalCondition.missing]}',
      _ => group,
    };
    final group = groups.contains(_group) ? _group : '전체';
    final visible = widget.items.where((item) {
      final usage = widget.usageOf(item);
      if (query.isNotEmpty) {
        return '${widget.codeOf(item)} ${usage.name} ${usage.question} ${usage.group}'
            .toLowerCase()
            .contains(query);
      }
      if (!_all) return widget.isStarter(item);
      return switch (group) {
        '전체' => true,
        '주의·위험' => widget.conditionOf(item) == SignalCondition.attention,
        '미확인' => widget.conditionOf(item) == SignalCondition.missing,
        _ => usage.group == group,
      };
    }).toList();

    return CustomScrollView(
      key: const ValueKey('signal-explorer-scroll'),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...widget.header,
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: PageStorage(
                  bucket: _guideBucket,
                  child: Material(
                    color: Colors.transparent,
                    child: DsExpandable(
                      title: '지표를 읽는 순서',
                      subtitle: '같은 신호를 여러 번 세지 않기',
                      children: [
                        Text(widget.readingOrder),
                        const SizedBox(height: 8),
                        const Text(
                          '색은 각 지표의 규칙 해석입니다. 점수를 성공 확률로 읽거나 비슷한 지표를 독립적인 증거로 더하지 마세요.',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  key: const ValueKey('signal-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '지표 이름 또는 궁금한 점 검색',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '검색 지우기',
                            onPressed: () => setState(_search.clear),
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: DsSegmentedTabs(
                  items: const ['먼저 볼 지표', '전체 지표'],
                  selectedIndex: _all ? 1 : 0,
                  onChanged: (value) => setState(() {
                    _all = value == 1;
                    _search.clear();
                  }),
                ),
              ),
              if (_all && query.isEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                    child: Row(
                      children: [
                        for (final item in groups)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              materialTapTargetSize:
                                  MaterialTapTargetSize.padded,
                              visualDensity: VisualDensity.standard,
                              key: ValueKey('signal-filter-$item'),
                              label: Text(groupLabel(item)),
                              selected: group == item,
                              onSelected: (_) => setState(() => _group = item),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: DsSpacing.lg,
                      runSpacing: DsSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          query.isNotEmpty
                              ? '전체 ${widget.items.length}개에서 검색 · ${visible.length}개 결과'
                              : '${visible.length}개 표시 · 전체 ${widget.items.length}개',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Semantics(
                          label: '지표 보기',
                          child: SegmentedButton<SignalViewMode>(
                            key: const ValueKey('signal-view-toggle'),
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: SignalViewMode.heatmap,
                                icon: Icon(Icons.grid_view_rounded, size: 16),
                                label: Text('히트맵'),
                              ),
                              ButtonSegment(
                                value: SignalViewMode.list,
                                icon: Icon(Icons.view_list_rounded, size: 16),
                                label: Text('목록'),
                              ),
                            ],
                            selected: {view},
                            onSelectionChanged: (selection) {
                              FocusManager.instance.primaryFocus?.unfocus();
                              ref
                                      .read(
                                        signalViewModeProvider(
                                          widget.viewId,
                                        ).notifier,
                                      )
                                      .state =
                                  selection.single;
                            },
                            style: ButtonStyle(
                              minimumSize: const WidgetStatePropertyAll(
                                Size(0, 48),
                              ),
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(horizontal: 12),
                              ),
                              textStyle: WidgetStatePropertyAll(
                                Theme.of(
                                  context,
                                ).textTheme.labelLarge?.copyWith(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (view == SignalViewMode.heatmap) ...[
                      const SizedBox(height: DsSpacing.sm),
                      Text(
                        '색은 기존 지표의 판정 · 확인 불가는 회색',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (visible.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(
                    query.isEmpty
                        ? '이 범주에 표시할 지표가 없습니다.'
                        : '일치하는 지표가 없습니다. 다른 이름이나 질문으로 찾아보세요.',
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.filter_alt_off_outlined),
                    label: const Text('전체 지표 보기'),
                    onPressed: () => setState(() {
                      _search.clear();
                      _all = true;
                      _group = '전체';
                    }),
                  ),
                ],
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          sliver: view == SignalViewMode.heatmap
              ? SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    final minWidth = 64 + 160 * (scale - 1).clamp(0.0, 10.0);
                    final columns =
                        ((constraints.crossAxisExtent + DsSpacing.sm) /
                                (minWidth + DsSpacing.sm))
                            .floor()
                            .clamp(1, 4);
                    return SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisExtent: 40 + 143 * scale,
                        mainAxisSpacing: DsSpacing.sm,
                        crossAxisSpacing: DsSpacing.sm,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (_, index) => widget.itemBuilder(visible[index], view),
                        childCount: visible.length,
                      ),
                    );
                  },
                )
              : SliverList.separated(
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) =>
                      widget.itemBuilder(visible[index], view),
                ),
        ),
      ],
    );
  }
}

class SignalHeatmapTile extends StatelessWidget {
  const SignalHeatmapTile({
    super.key,
    required this.usage,
    required this.code,
    required this.stateLabel,
    required this.color,
    required this.onTap,
    this.value,
  });
  final IndicatorUsage usage;
  final String code, stateLabel;
  final Color color;
  final VoidCallback onTap;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final secondaryText = theme.brightness == Brightness.dark
        ? const Color(0xFFF1F1F2)
        : scheme.onSurfaceVariant;
    void open() {
      FocusManager.instance.primaryFocus?.unfocus();
      onTap();
    }

    return Semantics(
      button: true,
      label:
          '${usage.name}, $code, $stateLabel${value == null ? '' : ', $value'}',
      hint: '지표 상세 보기',
      onTap: open,
      child: ExcludeSemantics(
        child: Material(
          color: Color.alphaBlend(color.withValues(alpha: .18), scheme.surface),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(7)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: open,
            child: Padding(
              padding: const EdgeInsets.all(DsSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    preventKoreanOrphanWrap(usage.name),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 12,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: DsSpacing.xs),
                  Text(
                    code,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: secondaryText,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    stateLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 12,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (value != null) ...[
                    const SizedBox(height: DsSpacing.xs),
                    Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: secondaryText,
                        fontSize: 12,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SignalListTile extends StatelessWidget {
  const SignalListTile({
    super.key,
    required this.usage,
    required this.code,
    required this.stateLabel,
    required this.color,
    required this.onTap,
    this.value,
  });
  final IndicatorUsage usage;
  final String code;
  final String stateLabel;
  final Color color;
  final VoidCallback onTap;
  final String? value;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.surface,
    borderRadius: BorderRadius.circular(12),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () {
        FocusManager.instance.primaryFocus?.unfocus();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  usage.name,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        stateLabel,
                        style: TextStyle(
                          color: color,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                Text(code, style: DsTextStyles.body),
                if (value != null)
                  Text(
                    value!,
                    style: DsTextStyles.numeric.copyWith(fontSize: 14),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              usage.question,
              style: const TextStyle(
                fontSize: 14,
                height: 1.45,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class SignalReadingHelp extends StatelessWidget {
  const SignalReadingHelp({super.key, required this.usage});
  final IndicatorUsage usage;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('함께 확인할 것', style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 4),
      Text(usage.nextCheck),
      const SizedBox(height: 12),
      Text('이렇게 오해하지 않기', style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 4),
      Text(usage.pitfall),
    ],
  );
}
