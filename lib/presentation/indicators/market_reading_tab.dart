import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/date_format.dart';
import '../../domain/bigloop/advisory_reading.dart';
import '../../domain/bigloop/advisory_scorecard.dart';
import '../../domain/indicators/indicator_models.dart';
import '../../domain/macro/macro_models.dart';
import '../../providers/bigloop_provider.dart';
import '../../providers/indicator_provider.dart';
import '../../providers/macro_provider.dart';
import '../../providers/market_provider.dart';
import '../macro/macro_tab.dart';
import '../shell/nav_state.dart';
import 'indicator_explanation_sheet.dart';
import 'market_pulse.dart';
import 'price_comparison_card.dart';
import '../widgets/korean_text.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import '../widgets/workspace_heading.dart';

class MarketReadingTab extends ConsumerWidget {
  const MarketReadingTab({
    super.key,
    required this.onInspectIndicators,
    this.onInspectMacro,
  });
  final VoidCallback? onInspectMacro;
  final VoidCallback onInspectIndicators;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final opinion = ref.watch(bigloopAdvisoryProvider);
    final symbol = ref.watch(selectedMarketSymbolProvider);
    final configured = ref.watch(marketQuoteRepositoryProvider) != null;
    return ListView(
      key: const PageStorageKey('market-reading'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        WorkspaceHeading(
          title: '시장의 방향 읽기',
          description: '${symbol.normalizedSymbol} 종목 지표 + 거시 지표',
          action: TextButton(
            onPressed: onInspectIndicators,
            child: const Text('종목 변경'),
          ),
        ),
        if (!configured)
          const SectionCard(child: Text('종목 일봉 미연결 · 데모 가격은 해석에서 제외합니다.')),
        opinion.when(
          skipLoadingOnRefresh: false,
          loading: () => const SectionCard(
            title: '시장 근거 확인 중',
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: LinearProgressIndicator(),
            ),
          ),
          error: (_, _) => SectionCard(
            title: '시장 해석을 불러오지 못했습니다',
            child: TextButton(
              onPressed: () {
                ref.invalidate(selectedMarketPairProvider);
                ref.invalidate(macroDashboardProvider);
                ref.invalidate(bigloopAdvisoryProvider);
              },
              child: const Text('다시 시도'),
            ),
          ),
          data: (value) => MarketReadingCard(opinion: value),
        ),
        const PriceComparisonCard(),
        MarketPulse(onSeeAll: onInspectMacro),
        SectionCard(
          title: '판단에서 배분으로',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '미래 가격이나 수익률 예측이 아닙니다. 확인한 근거를 바탕으로 큰루프의 위험 수준과 배분을 검토하세요.',
              ),
              const SizedBox(height: 8),
              if (onInspectMacro != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('1. 거시 여건 확인'),
                  subtitle: const Text('금리·자금, 경기, 주요 발표'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onInspectMacro,
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('2. 종목 근거 확인'),
                subtitle: const Text('추세, 과열, 거래량을 함께 보기'),
                trailing: const Icon(Icons.chevron_right),
                onTap: onInspectIndicators,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () {
                  ref.read(strategyWorkspaceProvider.notifier).state =
                      StrategyWorkspace.allocation;
                  StatefulNavigationShell.of(context).goBranch(4);
                },
                icon: const Icon(Icons.account_tree_outlined),
                label: const Text('큰루프에서 검토'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class MarketReadingCard extends ConsumerWidget {
  const MarketReadingCard({super.key, required this.opinion});
  final AdvisoryOpinion opinion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = AdvisoryReading(opinion);
    final macro = ref.watch(macroDashboardProvider).asData?.value;
    final indicators = {
      for (final s
          in ref.watch(selectedIndicatorStatusesProvider).asData?.value ??
              const <IndicatorStatus>[])
        'indicator.${s.family.name}': s,
    };
    final macros = {
      for (final s in macro?.statuses ?? const <MacroIndicatorStatus>[])
        'macro.${s.id.name}': s,
    };
    String? name(String id) => indicators[id]?.title ?? macros[id]?.title;
    String readable(String message) => message
        .replaceAll('카테고리 무효 — 유효 지표', '범주 보류 · 확인된 지표')
        .replaceAllMapped(
          RegExp(r'(indicator|macro)\.[a-zA-Z0-9]+'),
          (match) => name(match[0]!) ?? '미연결 지표',
        );
    Widget evidenceTile(AdvisoryEvidence e) {
      final indicator = indicators[e.sourceId], status = macros[e.sourceId];
      final date = indicator?.dataContext?.priceAsOf ?? status?.updatedAt;
      final open = indicator != null
          ? () => showIndicatorExplanationSheet(context, indicator)
          : status != null && macro != null
          ? () => showMacroDetails(context, macro, status)
          : null;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: open,
        title: Text(name(e.sourceId) ?? e.category.label),
        subtitle: Text(
          [
            e.category.label,
            AdvisoryReading.stanceLabel(e.stance.toDouble()),
            if (date != null) dateDash(date),
          ].join(' · '),
        ),
        trailing: open != null ? const Icon(Icons.chevron_right) : null,
      );
    }

    final asOf = opinion.asOf.toLocal();
    return SectionCard(
      key: const ValueKey('market-reading-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '현재 해석 · 규칙 기반',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              if (opinion.inputCount > 0)
                Text(
                  '유효 지표 ${opinion.validCount}/${opinion.inputCount}개',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.seriesPrimary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          if (opinion.inputCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(
                value: opinion.validCount / opinion.inputCount,
                color: AppColors.seriesPrimary,
                backgroundColor: AppColors.border,
                minHeight: 4,
                borderRadius: BorderRadius.circular(3),
                semanticsLabel: '유효한 관측 비율',
              ),
            ),

          const SizedBox(height: 12),
          KoreanText(
            reading.headline,
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          KoreanText(reading.explanation),
          const SizedBox(height: 24),
          for (final category in AdvisoryCategory.values)
            _EvidenceRow(
              category: category,
              score: opinion.categoryScores[category],
            ),
          const SizedBox(height: 16),
          Text(
            '데이터 충족도 ${reading.coverageLabel} · ${opinion.categoryScores.length}/4개 범주',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          KoreanText(
            '요약 생성 ${asOf.month}/${asOf.day} ${asOf.hour.toString().padLeft(2, '0')}:${asOf.minute.toString().padLeft(2, '0')} · 원자료 기준일은 각 지표에서 확인',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (opinion.caveats.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              readable(opinion.caveats.first),
              style: const TextStyle(color: AppColors.warning),
            ),
          ],
          const SizedBox(height: 8),
          // Own PageStorage prevents scroll-offset / expansion-state collisions.
          PageStorage(
            bucket: PageStorageBucket(),
            child: ExpansionTile(
              key: const PageStorageKey('market-reading-evidence'),
              tilePadding: EdgeInsets.zero,
              title: const Text('근거와 제한 보기'),
              children: [
                for (final e in opinion.topEvidence) evidenceTile(e),
                for (final caveat in opinion.caveats)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(readable(caveat)),
                  ),
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('데이터 충족도는 예측 적중률이 아닙니다. 지표별 발표·갱신 주기는 서로 다릅니다.'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EvidenceRow extends StatelessWidget {
  const _EvidenceRow({required this.category, required this.score});
  final AdvisoryCategory category;
  final double? score;

  @override
  Widget build(BuildContext context) {
    final value = score;
    final stance = AdvisoryReading.stanceLabel(value);
    final text = Text(
      stance,
      style: TextStyle(
        color: value == null
            ? AppColors.textMuted
            : value < 0
            ? AppColors.focusAmber
            : value > 0
            ? AppColors.seriesPrimary
            : AppColors.textSecondary,
        fontWeight: FontWeight.w600,
        fontSize: 14,
      ),
      textAlign: TextAlign.end,
    );
    final bar = SizedBox(
      height: 20,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          Container(width: 2, height: 12, color: AppColors.textMuted),
          if (value != null)
            Align(
              alignment: Alignment(value.clamp(-1.0, 1.0), 0),
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: value < 0
                      ? AppColors.focusAmber
                      : value > 0
                      ? AppColors.seriesPrimary
                      : AppColors.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
    return Semantics(
      excludeSemantics: true,
      label: '${category.label}, $stance',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            if (box.maxWidth < 244 * scale) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    children: [Text(category.label), text],
                  ),
                  bar,
                ],
              );
            }
            return Row(
              children: [
                SizedBox(width: 68 * scale, child: Text(category.label)),
                Expanded(child: bar),
                SizedBox(width: 78 * scale, child: text),
              ],
            );
          },
        ),
      ),
    );
  }
}
