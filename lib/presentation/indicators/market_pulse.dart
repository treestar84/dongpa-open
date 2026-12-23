import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../domain/macro/macro_models.dart';
import '../../domain/market/observation_age.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/macro_provider.dart';
import '../design_system/ds_tokens.dart';
import '../macro/macro_tab.dart';
import '../theme/colors.dart';
import '../widgets/korean_text.dart';
import '../widgets/section_card.dart';

/// A short reading list from the same macro snapshot, not a second score.
const _focus = {
  MacroIndicatorId.volatility: ('변동성 VIX', 'FRED'),
  MacroIndicatorId.creditRisk: ('하이일드 금리차', 'FRED'),
  MacroIndicatorId.yieldCurve: ('10년–3개월 금리차', 'FRED'),
  MacroIndicatorId.putCallRatio: ('풋·콜 비율', 'Cboe'),
  MacroIndicatorId.semiconductorCycle: ('반도체 생산 전년비', 'FRED'),
  MacroIndicatorId.capexCycle: ('자본재 주문 전년비', 'FRED'),
};

enum _Filter { attention, unavailable }

class MarketPulse extends ConsumerStatefulWidget {
  const MarketPulse({super.key, this.onSeeAll});
  final VoidCallback? onSeeAll;
  @override
  ConsumerState<MarketPulse> createState() => _MarketPulseState();
}

class _MarketPulseState extends ConsumerState<MarketPulse> {
  _Filter? _filter;

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(macroDashboardProvider);
    final now = ref.watch(dongpaNowProvider);
    return SectionCard(
      key: const ValueKey('macro-pulse'),
      child: snapshot.when(
        skipLoadingOnRefresh: false,
        loading: () => const LinearProgressIndicator(),
        error: (_, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('거시 지표를 불러오지 못했습니다.', style: DsTextStyles.body),
            TextButton.icon(
              onPressed: () => ref.invalidate(macroDashboardProvider),
              icon: const Icon(Icons.refresh),
              label: const Text('거시 자료 다시 조회'),
            ),
          ],
        ),
        data: (data) {
          final items = {for (final item in data.statuses) item.id: item};
          final entries = [
            for (final id in _focus.keys)
              (id: id, status: items[id], age: macroAge(items[id], now)),
          ];
          final missing = entries.where((e) => e.age != ObservationAge.current);
          final risky = entries.where(
            (e) =>
                e.age == ObservationAge.current &&
                e.status?.needsAttention == true,
          );
          final visible = switch (_filter) {
            _Filter.attention => risky,
            _Filter.unavailable => missing,
            null => entries,
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('주요 거시 지표', style: DsTextStyles.pageTitle),
                  if (widget.onSeeAll != null)
                    TextButton(
                      onPressed: widget.onSeeAll,
                      child: const Text('전체 보기'),
                    ),
                ],
              ),
              KoreanText(
                '유효 ${entries.length - missing.length}/${entries.length}개 · 카드를 눌러 출처와 판정 기준 확인',
                style: DsTextStyles.body,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (type, label) in [
                    (_Filter.attention, '주의·위험 ${risky.length}'),
                    (_Filter.unavailable, '미확인 ${missing.length}'),
                  ])
                    FilterChip(
                      key: ValueKey('pulse-filter-${type.name}'),
                      label: Text(label),
                      selected: _filter == type,
                      onSelected: (v) =>
                          setState(() => _filter = v ? type : null),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (visible.isEmpty)
                TextButton(
                  onPressed: () => setState(() => _filter = null),
                  child: const Text('일치하는 지표가 없습니다 · 필터 해제'),
                )
              else
                LayoutBuilder(
                  builder: (context, box) {
                    final scale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    final columns = ((box.maxWidth + 8) / (142 * scale + 8))
                        .floor()
                        .clamp(1, 3);
                    final width = (box.maxWidth - (columns - 1) * 8) / columns;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final item in visible)
                          SizedBox(
                            width: width,
                            child: _Observation(
                              id: item.id,
                              status: item.status,
                              age: item.age,
                              onTap: item.status == null
                                  ? null
                                  : () => showMacroDetails(
                                      context,
                                      data,
                                      item.status!,
                                    ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              if (!data.fredConfigured)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'FRED 자료는 설정에서 API 키를 연결하면 표시됩니다.',
                    style: DsTextStyles.body,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Observation extends StatelessWidget {
  const _Observation({
    required this.id,
    required this.status,
    required this.age,
    required this.onTap,
  });
  final MacroIndicatorId id;
  final MacroIndicatorStatus? status;
  final ObservationAge age;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (label, source) = _focus[id]!;
    final item = status;
    final day = item?.updatedAt;
    final current = age == ObservationAge.current && item != null;
    final alert = current && item.needsAttention;
    final note = current ? item.displayLabel : age.label;
    final value = current ? item.valueLabel : '—';
    final date = day == null ? '날짜 없음' : dateDash(day);
    return Semantics(
      key: ValueKey('pulse-${id.name}'),
      label: '$label, $value, $note, $source $date',
      button: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(DsRadius.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: DsTextStyles.body.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(value, style: DsTextStyles.value.copyWith(fontSize: 22)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(
                      alert
                          ? Icons.warning_amber_rounded
                          : current
                          ? Icons.check_circle_outline
                          : Icons.remove_circle_outline,
                      size: 16,
                      color: alert
                          ? AppColors.focusAmber
                          : AppColors.textSecondary,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        note,
                        style: DsTextStyles.body.copyWith(
                          color: alert
                              ? AppColors.focusAmber
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                    if (onTap != null)
                      const Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  '$source · $date',
                  style: DsTextStyles.body.copyWith(
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
