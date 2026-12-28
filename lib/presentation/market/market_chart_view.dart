import 'dart:math' as math;

import 'package:candlesticks/candlesticks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/indicators/indicator_calculators.dart';
import '../../domain/indicators/indicator_chart_constants.dart';
import '../../domain/indicators/indicator_models.dart';
import '../../domain/indicators/indicator_chart_support.dart';
import '../../domain/market/market_models.dart';
import '../../providers/indicator_provider.dart';
import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import '../design_system/ds_motion.dart';
import 'market_detail_content.dart';
import 'market_format.dart';
import 'market_bar_inspector.dart';

const double _candlesticksPriceAxisWidth = 60;
const double _candlesticksDateAxisHeight = 20;

class ChartView extends ConsumerWidget {
  const ChartView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bars = currentMarketValue(ref.watch(selectedMarketChartBarsProvider));
    final interval = ref.watch(selectedMarketChartIntervalProvider);
    final symbol = ref.watch(selectedMarketSymbolProvider);
    final mode = ref.watch(marketDataModeProvider);
    final source = ref.watch(marketQuoteRepositoryProvider);
    final applied = ref.watch(appliedChartIndicatorsProvider);
    final values = bars.valueOrNull;
    final snapshot = values == null || values.isEmpty
        ? null
        : _ChartSelection(
            symbol: symbol,
            interval: interval,
            bars: values,
            source: source,
            mode: mode,
            applied: Set.unmodifiable(applied),
          );
    return Column(
      children: [
        ColoredBox(
          color: AppColors.surface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                for (final item in MarketChartInterval.values)
                  Expanded(
                    child: _IntervalButton(
                      interval: item,
                      selected: interval == item,
                    ),
                  ),
                IconButton(
                  tooltip: '캔들 차트 크게 보기',
                  onPressed: snapshot == null || snapshot.bars.length < 2
                      ? null
                      : () => _openSheet(context, snapshot, inspect: false),
                  icon: const Icon(Icons.open_in_full, size: 20),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: bars.when(
            loading: () => MarketNotice(
              symbol: symbol,
              child: const EmptyMarketData(message: '차트 조회 중'),
            ),
            error: (_, _) => MarketNotice(
              symbol: symbol,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('차트 자료를 확인할 수 없습니다.'),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const ValueKey('market-chart-retry'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => ref.read(marketRefreshProvider)(),
                    icon: const Icon(Icons.refresh),
                    label: const Text('다시 시도'),
                  ),
                ],
              ),
            ),
            data: (_) => snapshot == null
                ? MarketNotice(
                    symbol: symbol,
                    child: const EmptyMarketData(message: '차트 데이터 없음'),
                  )
                : _ChartBody(key: ObjectKey(snapshot.bars), snapshot: snapshot),
          ),
        ),
      ],
    );
  }
}

/// Capture an immutable, completed response. A repeated request for the same
/// symbol, venue and interval must still invalidate an open sheet.
class _ChartSelection {
  const _ChartSelection({
    required this.symbol,
    required this.interval,
    required this.source,
    required this.bars,
    required this.mode,
    required this.applied,
  });
  final MarketSymbol symbol;
  final MarketChartInterval interval;
  final MarketQuoteRepository? source;
  final List<MarketChartBar> bars;
  final MarketDataMode mode;
  final Set<IndicatorFamily> applied;

  String get venue => bars.first.source?.exchange ?? symbol.quoteExchangeCode;
  bool get alternate => venue != symbol.quoteExchangeCode;
  String get unit => switch (interval) {
    MarketChartInterval.oneWeek => '주봉',
    MarketChartInterval.oneYear => '월봉',
    _ => '일봉',
  };
}

Future<void> _openSheet(
  BuildContext context,
  _ChartSelection snapshot, {
  required bool inspect,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: DsMotion.sheet(context),
    builder: (_) => UncontrolledProviderScope(
      container: container,
      child: FractionallySizedBox(
        heightFactor: .95,
        child: SafeArea(
          top: false,
          child: _ChartSheet(snapshot: snapshot, inspect: inspect),
        ),
      ),
    ),
  );
}

class _ChartSheet extends ConsumerWidget {
  const _ChartSheet({required this.snapshot, required this.inspect});
  final _ChartSelection snapshot;
  final bool inspect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = currentMarketValue(
      ref.watch(selectedMarketChartBarsProvider),
    );
    final source = ref.watch(marketQuoteRepositoryProvider);
    final selected = ref.watch(selectedMarketSymbolProvider);
    final interval = ref.watch(selectedMarketChartIntervalProvider);
    final mode = ref.watch(marketDataModeProvider);
    final valid =
        identical(current.valueOrNull, snapshot.bars) &&
        identical(source, snapshot.source) &&
        selected.listing == snapshot.symbol.listing &&
        interval == snapshot.interval &&
        mode.isDemo == snapshot.mode.isDemo &&
        mode.label == snapshot.mode.label;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  valid
                      ? '${snapshot.symbol.normalizedSymbol} · ${snapshot.interval.label}'
                      : '조회 변경',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: inspect ? '가격 탐색 닫기' : '차트 닫기',
                key: const ValueKey('market-chart-sheet-close'),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        Expanded(
          child: valid
              ? _ChartBody(snapshot: snapshot, expanded: true, inspect: inspect)
              : const Padding(
                  padding: EdgeInsets.all(16),
                  child: EmptyMarketData(
                    message: '조회 내용이 바뀌었습니다. 닫은 뒤 새 자료에서 다시 열어 주세요.',
                  ),
                ),
        ),
      ],
    );
  }
}

class _ChartBody extends StatelessWidget {
  const _ChartBody({
    super.key,
    required this.snapshot,
    this.expanded = false,
    this.inspect = false,
  });
  final _ChartSelection snapshot;
  final bool expanded;
  final bool inspect;

  @override
  Widget build(BuildContext context) {
    final bars = snapshot.bars;
    final start = marketDayLabel(bars.first.time);
    final end = marketDayLabel(bars.last.time);
    final overlays = snapshot.alternate
        ? <IndicatorFamily>{}
        : snapshot.applied;
    final panels = _appliedPanelIndicators(overlays).take(2).length;
    final venue = snapshot.venue;
    final request = snapshot.symbol.quoteExchangeCode;
    final source = snapshot.mode.label;
    return LayoutBuilder(
      builder: (context, box) {
        final pad = inspect ? MediaQuery.viewInsetsOf(context).bottom : 0.0;
        final priceHeight = math.max(
          expanded ? 330.0 : 248.0,
          box.maxHeight - (expanded ? 203 : 234) - panels * 64,
        );
        return SingleChildScrollView(
          key: ValueKey(
            inspect
                ? 'market-chart-inspector-scroll'
                : expanded
                ? 'market-chart-expanded-scroll'
                : 'market-chart-scroll',
          ),
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(12, 10, 12, 16 + pad),
          child: Column(
            key: ValueKey(
              expanded ? 'market-chart-sheet-content' : 'market-chart-visible',
            ),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!expanded && !inspect) MarketReadingNote(snapshot.symbol),
              if (expanded && !inspect) ...[
                Text(
                  snapshot.mode.isDemo
                      ? '데모 시세 · 실제 시세가 아닙니다'
                      : '수신한 시세 · 자동 갱신되지 않는 확대 보기',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
              ],
              Text(
                snapshot.alternate
                    ? '$source · 요청 $request · 대체 조회 $venue · 적용 지표 보류'
                    : '$source · $venue · USD',
                key: const ValueKey('market-chart-source'),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${snapshot.unit} · $start – $end · ${bars.length}개 봉',
                key: const ValueKey('market-chart-range'),
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              if (inspect)
                MarketBarInspector(bars: bars)
              else if (bars.length == 1) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text('봉 1개 · 가격만 확인할 수 있습니다.'),
                ),
                BarReading(bar: bars.single),
              ] else ...[
                if (!expanded)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('market-chart-inspect'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () =>
                          _openSheet(context, snapshot, inspect: true),
                      icon: const Icon(Icons.manage_search_rounded),
                      label: const Text('날짜별 가격 찾기'),
                    ),
                  ),
                const SizedBox(height: 6),
                _ChartInsightStrip(
                  bars: bars,
                  showAverages: !snapshot.alternate,
                ),
                const SizedBox(height: 6),
                const Text(
                  '기간등락 · 첫 시가 대비 마지막 종가',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
                _MarketCandlestickChart(
                  key: const ValueKey('market-current-price-trend'),
                  bars: bars,
                  appliedIndicators: overlays,
                  priceHeight: priceHeight,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _IntervalButton extends ConsumerWidget {
  const _IntervalButton({required this.interval, required this.selected});

  final MarketChartInterval interval;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Semantics(
      selected: selected,
      child: TextButton(
        key: selected
            ? ValueKey('market-interval-${interval.name}-selected')
            : null,
        onPressed: () =>
            ref.read(selectedMarketChartIntervalProvider.notifier).state =
                interval,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: EdgeInsets.zero,
          backgroundColor: selected
              ? AppColors.surfaceVariant
              : Colors.transparent,
          foregroundColor: selected
              ? AppColors.accentLight
              : AppColors.textMuted,
          animationDuration: DsMotion.duration(context, DsMotion.response),
        ),
        child: Text(
          interval.label,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _ChartInsightStrip extends StatelessWidget {
  const _ChartInsightStrip({required this.bars, required this.showAverages});
  final bool showAverages;

  final List<MarketChartBar> bars;

  @override
  Widget build(BuildContext context) {
    final stats = _ChartStats.fromBars(bars, showAverages: showAverages);
    if (stats == null) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _ChartInsightTile(
            label: '기간등락',
            value: barChangePercent(bars.first.open, bars.last.close),
            color: signedColor(bars.last.close - bars.first.open),
          ),
          _ChartInsightTile(label: '고가', value: marketPrice(stats.high)),
          _ChartInsightTile(label: '저가', value: marketPrice(stats.low)),
          if (stats.ma5 case final ma?)
            _ChartInsightTile(label: 'MA5', value: money(ma)),
          if (stats.ma20 case final ma?)
            _ChartInsightTile(label: 'MA20', value: money(ma)),
          _ChartInsightTile(label: '평균거래량', value: compactInt(stats.avgVolume)),
        ],
      ),
    );
  }
}

class _ChartInsightTile extends StatelessWidget {
  const _ChartInsightTile({
    required this.label,
    required this.value,
    this.color = AppColors.textPrimary,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 105),
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 14,
              fontFeatures: const [FontFeature.tabularFigures()],
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartStats {
  const _ChartStats({
    required this.high,
    required this.low,
    required this.ma5,
    required this.ma20,
    required this.avgVolume,
  });

  final double high;
  final double low;
  final double? ma5;
  final double? ma20;
  final int avgVolume;

  static _ChartStats? fromBars(
    List<MarketChartBar> bars, {
    required bool showAverages,
  }) {
    if (bars.isEmpty) return null;
    final sorted = bars;
    final high = sorted.map((bar) => bar.high).reduce((a, b) => a > b ? a : b);
    final low = sorted.map((bar) => bar.low).reduce((a, b) => a < b ? a : b);
    final ma5 = showAverages && sorted.length >= 5
        ? _movingAverageClose(sorted, 5)
        : null;
    final ma20 = showAverages && sorted.length >= 20
        ? _movingAverageClose(sorted, 20)
        : null;
    final avgVolume =
        (sorted.fold<BigInt>(
                  BigInt.zero,
                  (sum, bar) => sum + BigInt.from(bar.volume),
                ) ~/
                BigInt.from(sorted.length))
            .toInt();
    return _ChartStats(
      high: high,
      low: low,
      ma5: ma5,
      ma20: ma20,
      avgVolume: avgVolume,
    );
  }
}

double _movingAverageClose(List<MarketChartBar> sorted, int count) {
  final start = (sorted.length - count).clamp(0, sorted.length);
  final slice = sorted.sublist(start);
  return slice.fold<double>(0, (sum, bar) => sum + bar.close / slice.length);
}

class _MarketCandlestickChart extends StatefulWidget {
  const _MarketCandlestickChart({
    super.key,
    required this.bars,
    required this.appliedIndicators,
    required this.priceHeight,
  });

  final List<MarketChartBar> bars;
  final Set<IndicatorFamily> appliedIndicators;
  final double priceHeight;

  @override
  State<_MarketCandlestickChart> createState() =>
      _MarketCandlestickChartState();
}

class _MarketCandlestickChartState extends State<_MarketCandlestickChart> {
  final _controller = CandlesticksController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final overlays = _appliedPriceOverlayIndicators(widget.appliedIndicators);
    final selectedPanels = _appliedPanelIndicators(widget.appliedIndicators);
    final panels = selectedPanels.take(2).toList();
    return Column(
      children: [
        _ChartViewportControls(controller: _controller),
        if (widget.appliedIndicators.isNotEmpty)
          const Text(
            '차트 봉 기준 재계산 · 종목 지표의 일봉 기간과 다를 수 있습니다.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        if (selectedPanels.length > 2)
          const Text('하단 지표는 2개까지 표시합니다. 지표 상세에서 선택을 해제하세요.'),
        if (overlays.isNotEmpty || panels.isNotEmpty)
          _AppliedIndicatorLegend(indicators: {...overlays, ...panels}),
        const SizedBox(height: 6),
        SizedBox(
          height: widget.priceHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: Candlesticks(
                  candles: marketCandlesFromBars(widget.bars),
                  controller: _controller,
                  loadingWidget: const EmptyMarketData(),
                  style: CandleSticksStyle.dark(
                    chartBackgroundColor: AppColors.surface,
                    gridLineColor: AppColors.border,
                    axisTextColor: AppColors.textMuted,
                    candleBullColor: AppColors.marketUp,
                    candleBearColor: AppColors.marketDown,
                    volumeBullColor: AppColors.marketUp.withValues(alpha: 0.45),
                    volumeBearColor: AppColors.marketDown.withValues(
                      alpha: 0.45,
                    ),
                    crosshairLineColor: AppColors.textMuted,
                    crosshairLabelBackgroundColor: AppColors.surfaceVariant,
                    crosshairLabelTextColor: AppColors.textPrimary,
                    ohlcInfoTextColor: AppColors.textSecondary,
                    ohlcInfoBullColor: AppColors.marketUp,
                    ohlcInfoBearColor: AppColors.marketDown,
                    priceIndicatorBullBackgroundColor: AppColors.marketUp,
                    priceIndicatorBearBackgroundColor: AppColors.marketDown,
                    priceIndicatorTextColor: AppColors.textPrimary,
                    scaleButtonActiveBackgroundColor: AppColors.marketSelection,
                    scaleButtonActiveTextColor: AppColors.textPrimary,
                    scaleButtonInactiveBackgroundColor:
                        AppColors.surfaceVariant,
                    scaleButtonInactiveTextColor: AppColors.textSecondary,
                    loadingIndicatorColor: AppColors.marketUp,
                  ),
                ),
              ),
              if (overlays.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) {
                        return CustomPaint(
                          key: const ValueKey('market-chart-indicator-layer'),
                          painter: _PriceIndicatorOverlayPainter(
                            bars: widget.bars,
                            indicators: overlays,
                            viewport: _controller.value,
                            chartWidth: _controller.chartWidth,
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (panels.isNotEmpty) ...[
          const SizedBox(height: 6),
          SizedBox(
            key: const ValueKey('market-chart-indicator-panels'),
            height:
                panels.length *
                (MediaQuery.textScalerOf(context).scale(10) > 14 ? 86.0 : 64.0),
            child: _IndicatorPanelStack(
              bars: widget.bars,
              indicators: panels,
              controller: _controller,
            ),
          ),
        ],
      ],
    );
  }
}

class _ChartViewportControls extends StatelessWidget {
  const _ChartViewportControls({required this.controller});

  final CandlesticksController controller;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          const Expanded(
            child: Text(
              '길게 눌러 값 확인',
              style: TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
          ),
          _ChartControlButton(
            keyValue: 'market-chart-zoom-out',
            icon: Icons.zoom_out,
            tooltip: '축소',
            onTap: controller.zoomOut,
          ),
          const SizedBox(width: 4),
          _ChartControlButton(
            keyValue: 'market-chart-zoom-in',
            icon: Icons.zoom_in,
            tooltip: '확대',
            onTap: controller.zoomIn,
          ),
          const SizedBox(width: 4),
          _ChartControlButton(
            keyValue: 'market-chart-reset-latest',
            icon: Icons.keyboard_double_arrow_right,
            tooltip: '최신 봉으로 이동',
            onTap: () {
              if (DsMotion.reduced(context)) {
                controller.jumpTo(-10);
              } else {
                controller.animateTo(-10);
              }
            },
          ),
        ],
      ),
    );
  }
}

class _ChartControlButton extends StatelessWidget {
  const _ChartControlButton({
    required this.keyValue,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final String keyValue;
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: ValueKey(keyValue),
      tooltip: tooltip,
      onPressed: onTap,
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: Icon(icon, size: 22, color: AppColors.textSecondary),
    );
  }
}

class _AppliedIndicatorLegend extends StatelessWidget {
  const _AppliedIndicatorLegend({required this.indicators});

  final Set<IndicatorFamily> indicators;

  @override
  Widget build(BuildContext context) {
    final ordered = _orderedAppliedIndicators(indicators);
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final family in ordered)
          Container(
            key: ValueKey('market-chart-applied-${family.name}'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.surface.withValues(alpha: 0.78),
              border: Border.all(color: _indicatorChartColor(family)),
            ),
            child: Text(
              _indicatorShortLabel(family),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _indicatorChartColor(family),
                fontSize: 9,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
      ],
    );
  }
}

class _IndicatorPanelStack extends StatelessWidget {
  const _IndicatorPanelStack({
    required this.bars,
    required this.indicators,
    required this.controller,
  });

  final List<MarketChartBar> bars;
  final List<IndicatorFamily> indicators;
  final CandlesticksController controller;

  @override
  Widget build(BuildContext context) {
    final visible = indicators.take(2).toList(growable: false);
    return Column(
      children: [
        for (var index = 0; index < visible.length; index += 1) ...[
          if (index > 0) const SizedBox(height: 4),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.surfaceVariant.withValues(alpha: 0.52),
                border: Border.all(color: AppColors.border),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: controller,
                      builder: (context, _) {
                        return CustomPaint(
                          key: ValueKey(
                            'market-chart-panel-${visible[index].name}',
                          ),
                          painter: _PanelIndicatorPainter(
                            bars: bars,
                            indicator: visible[index],
                            viewport: controller.value,
                            chartWidth: controller.chartWidth,
                          ),
                        );
                      },
                    ),
                  ),
                  Positioned(
                    left: 8,
                    top: 6,
                    right: 8,
                    child: Text.rich(
                      key: ValueKey(
                        'market-chart-panel-label-${visible[index].name}',
                      ),
                      TextSpan(
                        children: [
                          TextSpan(
                            text: _indicatorShortLabel(visible[index]),
                            style: TextStyle(
                              color: _indicatorChartColor(visible[index]),
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (_latestPanelLabel(bars, visible[index])
                              case final latest?)
                            TextSpan(
                              text: '  $latest',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PriceIndicatorOverlayPainter extends CustomPainter {
  const _PriceIndicatorOverlayPainter({
    required this.bars,
    required this.indicators,
    required this.viewport,
    required this.chartWidth,
  });

  final List<MarketChartBar> bars;
  final List<IndicatorFamily> indicators;
  final CandlesticksViewport viewport;
  final double chartWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final sorted = _ascendingMarketBars(bars);
    if (sorted.length < 2) return;
    final drawingWidth = _chartDrawingWidth(chartWidth, size.width);
    final rect = Rect.fromLTWH(
      0,
      0,
      drawingWidth,
      size.height - _candlesticksDateAxisHeight,
    );
    if (rect.width <= 0 || rect.height <= 0) return;
    final series = <_ChartSeries>[];
    for (final family in indicators) {
      series.addAll(_priceSeriesFor(family, sorted));
    }
    if (series.isEmpty) return;
    final visibleRange = _visibleAscendingRange(
      count: sorted.length,
      viewport: viewport,
      chartWidth: rect.width,
    );
    final visibleBars = sorted.sublist(visibleRange.start, visibleRange.end);
    if (visibleBars.isEmpty) return;
    var minValue = visibleBars.map((bar) => bar.low).reduce(math.min);
    var maxValue = visibleBars.map((bar) => bar.high).reduce(math.max);
    if (minValue == maxValue) {
      minValue -= 1;
      maxValue += 1;
    }
    canvas.save();
    canvas.clipRect(rect);
    for (final item in series) {
      if (item.fillToValues != null) {
        _paintBand(
          canvas: canvas,
          rect: rect,
          valuesA: item.values,
          valuesB: item.fillToValues!,
          minValue: minValue,
          maxValue: maxValue,
          color: item.color.withValues(alpha: kIndicatorBandFillAlpha),
          viewport: viewport,
        );
      }
      _paintLine(
        canvas: canvas,
        rect: rect,
        values: item.values,
        minValue: minValue,
        maxValue: maxValue,
        paint: Paint()
          ..color = item.color
          ..strokeWidth = item.strokeWidth
          ..style = PaintingStyle.stroke,
        viewport: viewport,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PriceIndicatorOverlayPainter oldDelegate) {
    return oldDelegate.bars != bars ||
        oldDelegate.indicators != indicators ||
        oldDelegate.viewport != viewport ||
        oldDelegate.chartWidth != chartWidth;
  }
}

class _PanelIndicatorPainter extends CustomPainter {
  const _PanelIndicatorPainter({
    required this.bars,
    required this.indicator,
    required this.viewport,
    required this.chartWidth,
  });

  final List<MarketChartBar> bars;
  final IndicatorFamily indicator;
  final CandlesticksViewport viewport;
  final double chartWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final sorted = _ascendingMarketBars(bars);
    if (sorted.length < 2) return;
    final drawingWidth = _chartDrawingWidth(chartWidth, size.width);
    final rect = Rect.fromLTWH(0, 8, drawingWidth, size.height - 16);
    final color = _indicatorChartColor(indicator);
    final values = _panelValuesFor(indicator, sorted);
    if (values.isEmpty) return;
    final spec = panelChartSpecFor(indicator);
    canvas.save();
    canvas.clipRect(rect);
    if (indicator == IndicatorFamily.macd ||
        indicator == IndicatorFamily.squeezeMomentum) {
      if (spec?.zeroLine ?? false) {
        // 히스토그램은 중앙을 0선 기준으로 그리므로 중앙에 0선을 표시한다.
        _paintZeroLine(canvas, rect, rect.center.dy, label: '0');
      }
      _paintHistogram(canvas, rect, values, color, viewport);
      canvas.restore();
      return;
    }
    final visibleRange = _visibleAscendingRange(
      count: values.length,
      viewport: viewport,
      chartWidth: rect.width,
    );
    final finite = values
        .sublist(visibleRange.start, visibleRange.end)
        .whereType<double>()
        .where((value) => value.isFinite);
    if (finite.isEmpty) {
      canvas.restore();
      return;
    }
    var minValue = finite.reduce(math.min);
    var maxValue = finite.reduce(math.max);
    if (spec?.fixedRange != null) {
      minValue = spec!.fixedRange!.min;
      maxValue = spec.fixedRange!.max;
    } else {
      if (spec?.minVisible != null) {
        minValue = math.min(minValue, spec!.minVisible!);
      }
      if (spec?.maxVisible != null) {
        maxValue = math.max(maxValue, spec!.maxVisible!);
      }
      if (spec?.baseline != null) {
        minValue = math.min(minValue, spec!.baseline!);
        maxValue = math.max(maxValue, spec.baseline!);
      }
      if (spec?.zeroLine ?? false) {
        minValue = math.min(minValue, 0);
        maxValue = math.max(maxValue, 0);
      }
      if (minValue == maxValue) {
        minValue -= 1;
        maxValue += 1;
      }
    }
    if (spec != null) {
      for (final zone in spec.zones) {
        _paintZone(canvas, rect, zone, minValue, maxValue);
      }
      for (final threshold in spec.thresholds) {
        _paintThreshold(
          canvas,
          rect,
          threshold.value,
          minValue,
          maxValue,
          label: threshold.label,
        );
      }
      if (spec.zeroLine) {
        _paintThreshold(canvas, rect, 0, minValue, maxValue, label: '0');
      }
      if (spec.baseline != null) {
        _paintThreshold(
          canvas,
          rect,
          spec.baseline!,
          minValue,
          maxValue,
          label: spec.baselineLabel,
        );
      }
    }
    _paintLine(
      canvas: canvas,
      rect: rect,
      values: values,
      minValue: minValue,
      maxValue: maxValue,
      paint: Paint()
        ..color = color
        ..strokeWidth = 1.8
        ..style = PaintingStyle.stroke,
      viewport: viewport,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PanelIndicatorPainter oldDelegate) {
    return oldDelegate.bars != bars ||
        oldDelegate.indicator != indicator ||
        oldDelegate.viewport != viewport ||
        oldDelegate.chartWidth != chartWidth;
  }
}

List<Candle> marketCandlesFromBars(List<MarketChartBar> bars) {
  return [
    for (final bar in bars.reversed)
      Candle(
        date: bar.time,
        high: bar.high,
        low: bar.low,
        open: bar.open,
        close: bar.close,
        volume: bar.volume.toDouble(),
      ),
  ];
}

List<IndicatorFamily> _orderedAppliedIndicators(Set<IndicatorFamily> values) {
  return [
    for (final entry in defaultIndicatorRegistry)
      if (values.contains(entry.family) &&
          indicatorChartSupport(entry.family).available)
        entry.family,
  ];
}

List<IndicatorFamily> _appliedPriceOverlayIndicators(
  Set<IndicatorFamily> values,
) {
  return _orderedAppliedIndicators(values)
      .where((family) => !_isSeparatePanelIndicator(family))
      .toList(growable: false);
}

List<IndicatorFamily> _appliedPanelIndicators(Set<IndicatorFamily> values) {
  return _orderedAppliedIndicators(
    values,
  ).where(_isSeparatePanelIndicator).toList(growable: false);
}

bool _isSeparatePanelIndicator(IndicatorFamily family) {
  return switch (family) {
    IndicatorFamily.macd ||
    IndicatorFamily.rsiStochRsi ||
    IndicatorFamily.squeezeMomentum ||
    IndicatorFamily.relativeStrength ||
    IndicatorFamily.mansfieldRelativeStrength ||
    IndicatorFamily.adxDmi ||
    IndicatorFamily.onBalanceVolume ||
    IndicatorFamily.waveTrend ||
    IndicatorFamily.moneyFlowIndex => true,
    _ => false,
  };
}

String _indicatorShortLabel(IndicatorFamily family) {
  return switch (family) {
    IndicatorFamily.relativeStrength => 'RS',
    IndicatorFamily.mansfieldRelativeStrength => 'Mansfield',
    IndicatorFamily.trendTemplate => 'Trend',
    IndicatorFamily.squeezeMomentum => 'Squeeze',
    IndicatorFamily.macd => 'MACD',
    IndicatorFamily.rsiStochRsi => 'RSI',
    IndicatorFamily.bollingerBands => 'BB',
    IndicatorFamily.ichimokuCloud => 'Ichimoku',
    IndicatorFamily.smartMoneyConcept => 'SMC',
    IndicatorFamily.overlays => 'Donchian',
    IndicatorFamily.anchoredVwap => 'VWAP',
    IndicatorFamily.adxDmi => 'ADX',
    IndicatorFamily.onBalanceVolume => 'OBV',
    IndicatorFamily.volumeProfile => 'V.Profile',
    IndicatorFamily.superTrend => 'SuperTrend',
    IndicatorFamily.trendlineBreaks => 'Trendline',
    IndicatorFamily.waveTrend => 'WaveTrend',
    IndicatorFamily.moneyFlowIndex => 'MFI',
    IndicatorFamily.keltnerChannels => 'Keltner',
    IndicatorFamily.parabolicSar => 'PSAR',
    IndicatorFamily.hullMovingAverage => 'Hull MA',
    IndicatorFamily.intrabarStrength => '봉내부 강도',
    IndicatorFamily.barPositionReversal9 => '봉위치 반전',
    IndicatorFamily.barPositionDelta1 => '봉위치 델타',
    IndicatorFamily.high52wRatio => '52주 비율',
    IndicatorFamily.carhartMomentum => 'Carhart',
    IndicatorFamily.returnSkew60 => '수익률 왜도',
    IndicatorFamily.rollingBeta252 => '롤링 베타',
  };
}

Color _indicatorChartColor(IndicatorFamily family) {
  return switch (family) {
    IndicatorFamily.macd => AppColors.accentLight,
    IndicatorFamily.rsiStochRsi => const Color(0xFFB388FF),
    IndicatorFamily.bollingerBands => const Color(0xFF64B5F6),
    IndicatorFamily.ichimokuCloud => const Color(0xFF81C784),
    IndicatorFamily.anchoredVwap => const Color(0xFFFFD54F),
    IndicatorFamily.adxDmi => const Color(0xFFFF8A65),
    IndicatorFamily.onBalanceVolume => const Color(0xFFA5D6A7),
    IndicatorFamily.volumeProfile => const Color(0xFFCE93D8),
    IndicatorFamily.superTrend => const Color(0xFF4DD0E1),
    IndicatorFamily.squeezeMomentum => const Color(0xFFE57373),
    IndicatorFamily.overlays => const Color(0xFF90CAF9),
    IndicatorFamily.trendlineBreaks => const Color(0xFFFFAB91),
    IndicatorFamily.smartMoneyConcept => const Color(0xFFF48FB1),
    IndicatorFamily.trendTemplate => const Color(0xFFC5E1A5),
    IndicatorFamily.waveTrend => const Color(0xFF4FC3F7),
    IndicatorFamily.moneyFlowIndex => const Color(0xFF9CCC65),
    IndicatorFamily.keltnerChannels => const Color(0xFF7986CB),
    IndicatorFamily.parabolicSar => const Color(0xFFFFB74D),
    IndicatorFamily.hullMovingAverage => const Color(0xFF4DB6AC),
    IndicatorFamily.intrabarStrength => const Color(0xFF80CBC4),
    IndicatorFamily.barPositionReversal9 => const Color(0xFF9FA8DA),
    IndicatorFamily.barPositionDelta1 => const Color(0xFFB39DDB),
    IndicatorFamily.high52wRatio => const Color(0xFFAED581),
    IndicatorFamily.carhartMomentum => const Color(0xFF4DD0E1),
    IndicatorFamily.returnSkew60 => const Color(0xFFEF9A9A),
    IndicatorFamily.rollingBeta252 => const Color(0xFFFFCC80),
    IndicatorFamily.relativeStrength ||
    IndicatorFamily.mansfieldRelativeStrength => const Color(0xFFFFF59D),
  };
}

List<MarketChartBar> _ascendingMarketBars(List<MarketChartBar> bars) {
  return [...bars]..sort((a, b) => a.time.compareTo(b.time));
}

List<_ChartSeries> _priceSeriesFor(
  IndicatorFamily family,
  List<MarketChartBar> bars,
) {
  final color = _indicatorChartColor(family);
  return switch (family) {
    IndicatorFamily.bollingerBands => _bollingerOverlaySeries(bars, color),
    IndicatorFamily.ichimokuCloud => _ichimokuOverlaySeries(bars, color),
    IndicatorFamily.anchoredVwap => [
      _ChartSeries(values: _vwapValues(bars), color: color, strokeWidth: 1.8),
    ],
    IndicatorFamily.volumeProfile => _volumeProfileOverlaySeries(bars, color),
    IndicatorFamily.overlays => _donchianOverlaySeries(bars, color),
    IndicatorFamily.superTrend => [
      _ChartSeries(
        values: superTrendLineValuesForChart(bars),
        color: color,
        strokeWidth: 2,
      ),
    ],
    IndicatorFamily.trendlineBreaks => _trendlineOverlaySeries(bars, color),
    IndicatorFamily.smartMoneyConcept => _recentRangeOverlaySeries(
      bars,
      color,
      21,
    ),
    IndicatorFamily.trendTemplate => [
      _ChartSeries(
        values: _smaValues(bars, 50),
        color: color,
        strokeWidth: 1.6,
      ),
      _ChartSeries(
        values: _smaValues(bars, 200),
        color: color.withValues(alpha: 0.72),
        strokeWidth: 1.2,
      ),
    ],
    IndicatorFamily.keltnerChannels => _keltnerOverlaySeries(bars, color),
    IndicatorFamily.parabolicSar => [
      // PSAR은 원래 점(dot)으로 그리지만 라인 페인터만 있어 얇은 추종선으로
      // 근사한다(가격 위/아래 위치·플립은 그대로 드러난다).
      _ChartSeries(
        values: parabolicSarSeries(bars),
        color: color,
        strokeWidth: 1.2,
      ),
    ],
    IndicatorFamily.hullMovingAverage => [
      _ChartSeries(
        values: hullMaSeries(bars, 9),
        color: color,
        strokeWidth: 1.8,
      ),
      _ChartSeries(
        values: hullMaSeries(bars, 55),
        color: color.withValues(alpha: 0.6),
        strokeWidth: 1.2,
      ),
    ],
    _ => const <_ChartSeries>[],
  };
}

List<_ChartSeries> _keltnerOverlaySeries(
  List<MarketChartBar> bars,
  Color color,
) {
  final closes = bars.map((bar) => bar.close).toList();
  final middle = _emaValues(closes, 20);
  final atr = _atrRmaValues(bars, 10);
  final upper = <double?>[];
  final lower = <double?>[];
  for (var index = 0; index < bars.length; index += 1) {
    final mid = middle[index];
    final range = atr[index];
    if (mid == null || range == null) {
      upper.add(null);
      lower.add(null);
      continue;
    }
    upper.add(mid + 2.0 * range);
    lower.add(mid - 2.0 * range);
  }
  return [
    _ChartSeries(
      values: upper,
      fillToValues: lower,
      color: color,
      strokeWidth: 1.2,
    ),
    _ChartSeries(values: middle, color: color, strokeWidth: 1.1),
    _ChartSeries(values: lower, color: color, strokeWidth: 1.2),
  ];
}

/// Wilder RMA 기반 ATR 시리즈(첫 [period]봉 TR 평균 시드).
List<double?> _atrRmaValues(List<MarketChartBar> bars, int period) {
  final out = List<double?>.filled(bars.length, null);
  if (bars.length <= period) return out;
  final tr = <double>[
    for (var index = 0; index < bars.length; index += 1)
      index == 0
          ? bars[index].high - bars[index].low
          : math.max(
              bars[index].high - bars[index].low,
              math.max(
                (bars[index].high - bars[index - 1].close).abs(),
                (bars[index].low - bars[index - 1].close).abs(),
              ),
            ),
  ];
  var rma = tr.take(period).reduce((a, b) => a + b) / period;
  out[period - 1] = rma;
  for (var index = period; index < tr.length; index += 1) {
    rma = (rma * (period - 1) + tr[index]) / period;
    out[index] = rma;
  }
  return out;
}

List<_ChartSeries> _bollingerOverlaySeries(
  List<MarketChartBar> bars,
  Color color,
) {
  final basis = _smaValues(bars, 20);
  final upper = <double?>[];
  final lower = <double?>[];
  for (var index = 0; index < bars.length; index += 1) {
    if (index < 19) {
      upper.add(null);
      lower.add(null);
      continue;
    }
    final slice = bars.sublist(index - 19, index + 1);
    final mean = basis[index]!;
    final variance =
        slice
            .map((bar) => math.pow(bar.close - mean, 2).toDouble())
            .reduce((a, b) => a + b) /
        slice.length;
    final deviation = math.sqrt(variance);
    upper.add(mean + 2 * deviation);
    lower.add(mean - 2 * deviation);
  }
  return [
    _ChartSeries(
      values: upper,
      fillToValues: lower,
      color: color,
      strokeWidth: 1.2,
    ),
    _ChartSeries(values: basis, color: color, strokeWidth: 1.1),
    _ChartSeries(values: lower, color: color, strokeWidth: 1.2),
  ];
}

List<_ChartSeries> _ichimokuOverlaySeries(
  List<MarketChartBar> bars,
  Color color,
) {
  final conversion = _midpointValues(bars, 9);
  final base = _midpointValues(bars, 26);
  final spanB = _midpointValues(bars, 52);
  final spanA = <double?>[];
  for (var index = 0; index < bars.length; index += 1) {
    final tenkan = conversion[index];
    final kijun = base[index];
    spanA.add(tenkan == null || kijun == null ? null : (tenkan + kijun) / 2);
  }
  return [
    _ChartSeries(
      values: spanA,
      fillToValues: spanB,
      color: color,
      strokeWidth: 1.1,
    ),
    _ChartSeries(values: conversion, color: color, strokeWidth: 1.2),
    _ChartSeries(
      values: base,
      color: color.withValues(alpha: 0.72),
      strokeWidth: 1.2,
    ),
  ];
}

List<_ChartSeries> _volumeProfileOverlaySeries(
  List<MarketChartBar> bars,
  Color color,
) {
  final recent = bars.length > 60 ? bars.sublist(bars.length - 60) : bars;
  if (recent.isEmpty) return const [];
  final low = recent.map((bar) => bar.low).reduce(math.min);
  final high = recent.map((bar) => bar.high).reduce(math.max);
  if (high <= low) return const [];
  const bins = 16;
  final bucket = List<double>.filled(bins, 0);
  final step = (high - low) / bins;
  for (final bar in recent) {
    final start = ((bar.low - low) / step).floor().clamp(0, bins - 1);
    final end = ((bar.high - low) / step).floor().clamp(0, bins - 1);
    final share = bar.volume / (end - start + 1);
    for (var index = start; index <= end; index += 1) {
      bucket[index] += share;
    }
  }
  var pocIndex = 0;
  for (var index = 1; index < bucket.length; index += 1) {
    if (bucket[index] > bucket[pocIndex]) pocIndex = index;
  }
  final poc = low + (pocIndex + 0.5) * step;
  return [
    _ChartSeries(
      values: List<double?>.filled(bars.length, poc),
      color: color,
      strokeWidth: 1.8,
    ),
  ];
}

List<_ChartSeries> _donchianOverlaySeries(
  List<MarketChartBar> bars,
  Color color,
) {
  final high = <double?>[];
  final low = <double?>[];
  final mid = <double?>[];
  for (var index = 0; index < bars.length; index += 1) {
    if (index < 19) {
      high.add(null);
      low.add(null);
      mid.add(null);
      continue;
    }
    final slice = bars.sublist(index - 19, index + 1);
    final upper = slice.map((bar) => bar.high).reduce(math.max);
    final lower = slice.map((bar) => bar.low).reduce(math.min);
    high.add(upper);
    low.add(lower);
    mid.add((upper + lower) / 2);
  }
  return [
    _ChartSeries(values: high, color: color, strokeWidth: 1.0),
    _ChartSeries(values: mid, color: color, strokeWidth: 1.4),
    _ChartSeries(values: low, color: color, strokeWidth: 1.0),
  ];
}

/// SuperTrend 라인 전체 시리즈.
///
/// 격자(indicator_calculator_support.dart의 superTrendSnapshot(), period=10,
/// multiplier=3.0)와 동일한 수식(HL2 ± multiplier×ATR, ATR은 Wilder RMA 평활)을
/// 매 봉마다 그대로 적용해 시리즈로 재구성한다. 마지막 값은 격자의
/// superTrendLine 메트릭과 항상 일치해야 한다.
List<double?> superTrendLineValuesForChart(
  List<MarketChartBar> bars, {
  int period = 10,
  double multiplier = 3.0,
}) {
  final values = List<double?>.filled(bars.length, null);
  if (bars.length < period) return values;
  final trueRanges = <double>[
    for (var index = 0; index < bars.length; index += 1)
      index == 0
          ? bars[index].high - bars[index].low
          : math.max(
              bars[index].high - bars[index].low,
              math.max(
                (bars[index].high - bars[index - 1].close).abs(),
                (bars[index].low - bars[index - 1].close).abs(),
              ),
            ),
  ];
  var atr = trueRanges.take(period).reduce((a, b) => a + b) / period;
  var middle = (bars[period - 1].high + bars[period - 1].low) / 2;
  var upperBand = middle + multiplier * atr;
  var lowerBand = middle - multiplier * atr;
  var line = upperBand;
  var uptrend = false;
  values[period - 1] = line;

  for (var index = period; index < bars.length; index += 1) {
    final trueRange = trueRanges[index];
    atr = ((atr * (period - 1)) + trueRange) / period;
    final bar = bars[index];
    middle = (bar.high + bar.low) / 2;
    final basicUpperBand = middle + multiplier * atr;
    final basicLowerBand = middle - multiplier * atr;
    final previous = bars[index - 1];
    final previousUpperBand = upperBand;
    final previousLowerBand = lowerBand;
    final previousLine = line;
    upperBand =
        basicUpperBand < previousUpperBand || previous.close > previousUpperBand
        ? basicUpperBand
        : previousUpperBand;
    lowerBand =
        basicLowerBand > previousLowerBand || previous.close < previousLowerBand
        ? basicLowerBand
        : previousLowerBand;
    if (previousLine == previousUpperBand) {
      uptrend = bar.close > upperBand;
    } else {
      uptrend = !(bar.close < lowerBand);
    }
    line = uptrend ? lowerBand : upperBand;
    values[index] = line;
  }
  return values;
}

/// 프랙탈 피봇(좌우 2봉 기준) 1점.
class _FractalPivot {
  const _FractalPivot(this.index, this.price);
  final int index;
  final double price;
}

/// 좌우 2봉보다 높은/낮은 확정 피봇 고점·저점을 검출한다.
List<_FractalPivot> _fractalPivots(
  List<MarketChartBar> bars, {
  required bool high,
}) {
  final result = <_FractalPivot>[];
  for (var index = 2; index < bars.length - 2; index += 1) {
    final value = high ? bars[index].high : bars[index].low;
    final isPivot = high
        ? value > bars[index - 1].high &&
              value > bars[index - 2].high &&
              value > bars[index + 1].high &&
              value > bars[index + 2].high
        : value < bars[index - 1].low &&
              value < bars[index - 2].low &&
              value < bars[index + 1].low &&
              value < bars[index + 2].low;
    if (isPivot) result.add(_FractalPivot(index, value));
  }
  return result;
}

/// 두 피봇을 잇는 직선을 현재 봉까지 연장한 값 시리즈.
List<double?> _pivotLineValues(
  List<MarketChartBar> bars,
  _FractalPivot start,
  _FractalPivot end,
) {
  final values = List<double?>.filled(bars.length, null);
  final run = end.index - start.index;
  if (run == 0) return values;
  final slope = (end.price - start.price) / run;
  for (var index = start.index; index < bars.length; index += 1) {
    values[index] = start.price + slope * (index - start.index);
  }
  return values;
}

/// 프랙탈 피봇 고점 2개를 잇는 상단 추세선 + 피봇 저점 2개를 잇는 하단
/// 추세선. 피봇이 2개 미만이면 해당 선은 그리지 않는다.
List<_ChartSeries> _trendlineOverlaySeries(
  List<MarketChartBar> bars,
  Color color,
) {
  final series = <_ChartSeries>[];
  final highs = _fractalPivots(bars, high: true);
  if (highs.length >= 2) {
    series.add(
      _ChartSeries(
        values: _pivotLineValues(
          bars,
          highs[highs.length - 2],
          highs[highs.length - 1],
        ),
        color: color,
        strokeWidth: 1.6,
      ),
    );
  }
  final lows = _fractalPivots(bars, high: false);
  if (lows.length >= 2) {
    series.add(
      _ChartSeries(
        values: _pivotLineValues(
          bars,
          lows[lows.length - 2],
          lows[lows.length - 1],
        ),
        color: color.withValues(alpha: 0.75),
        strokeWidth: 1.6,
      ),
    );
  }
  return series;
}

List<_ChartSeries> _recentRangeOverlaySeries(
  List<MarketChartBar> bars,
  Color color,
  int period,
) {
  if (bars.length < period) return const [];
  final slice = bars.sublist(bars.length - period);
  final high = slice.map((bar) => bar.high).reduce(math.max);
  final low = slice.map((bar) => bar.low).reduce(math.min);
  return [
    _ChartSeries(
      values: List<double?>.filled(bars.length, high),
      color: color,
      strokeWidth: 1.0,
    ),
    _ChartSeries(
      values: List<double?>.filled(bars.length, low),
      color: color,
      strokeWidth: 1.0,
    ),
  ];
}

List<double?> _panelValuesFor(
  IndicatorFamily family,
  List<MarketChartBar> bars,
) {
  return switch (family) {
    IndicatorFamily.macd => _macdHistogramValues(bars),
    IndicatorFamily.rsiStochRsi => wilderRsiValuesForChart(bars),
    IndicatorFamily.onBalanceVolume => _obvValues(bars),
    IndicatorFamily.waveTrend => _waveTrendPanelValues(bars),
    IndicatorFamily.moneyFlowIndex => _mfiPanelValues(bars),
    _ => const <double?>[],
  };
}

/// 패널 좌상단에 표시할 지표의 최신 값 라벨입니다. 값이 없으면 null.
String? _latestPanelLabel(List<MarketChartBar> bars, IndicatorFamily family) {
  final values = _panelValuesFor(family, _ascendingMarketBars(bars));
  for (var index = values.length - 1; index >= 0; index -= 1) {
    final value = values[index];
    if (value != null && value.isFinite) {
      return value.abs() >= 10000
          ? compactInt(value.round())
          : value.toStringAsFixed(1);
    }
  }
  return null;
}

/// WaveTrend WT1 시리즈(패널용). 계산기와 같은 첫 값 시드 EMA를 쓴다.
List<double?> _waveTrendPanelValues(List<MarketChartBar> bars) {
  if (bars.length < 5) return List<double?>.filled(bars.length, null);
  final ap = [for (final bar in bars) (bar.high + bar.low + bar.close) / 3];
  final esa = _emaFirstSeed(ap, 10);
  final d = _emaFirstSeed([
    for (var i = 0; i < ap.length; i += 1) (ap[i] - esa[i]).abs(),
  ], 10);
  final ci = [
    for (var i = 0; i < ap.length; i += 1)
      d[i] == 0 ? 0.0 : (ap[i] - esa[i]) / (0.015 * d[i]),
  ];
  final wt1 = _emaFirstSeed(ci, 21);
  return [for (final value in wt1) value];
}

List<double> _emaFirstSeed(List<double> values, int period) {
  final multiplier = 2 / (period + 1);
  var current = values.first;
  return [
    for (final value in values)
      current = (value - current) * multiplier + current,
  ];
}

/// MFI(14) 시리즈(패널용).
List<double?> _mfiPanelValues(List<MarketChartBar> bars, [int period = 14]) {
  final out = List<double?>.filled(bars.length, null);
  for (var i = period; i < bars.length; i += 1) {
    var positive = 0.0;
    var negative = 0.0;
    for (var j = i - period + 1; j <= i; j += 1) {
      final typical = (bars[j].high + bars[j].low + bars[j].close) / 3;
      final priorTypical =
          (bars[j - 1].high + bars[j - 1].low + bars[j - 1].close) / 3;
      final rawMoneyFlow = typical * bars[j].volume;
      if (typical > priorTypical) {
        positive += rawMoneyFlow;
      } else if (typical < priorTypical) {
        negative += rawMoneyFlow;
      }
    }
    out[i] = negative == 0 ? 100.0 : 100 - 100 / (1 + positive / negative);
  }
  return out;
}

List<double?> _smaValues(List<MarketChartBar> bars, int period) {
  final values = <double?>[];
  for (var index = 0; index < bars.length; index += 1) {
    if (index < period - 1) {
      values.add(null);
      continue;
    }
    final slice = bars.sublist(index - period + 1, index + 1);
    values.add(slice.fold<double>(0, (sum, bar) => sum + bar.close) / period);
  }
  return values;
}

List<double?> _midpointValues(List<MarketChartBar> bars, int period) {
  final values = <double?>[];
  for (var index = 0; index < bars.length; index += 1) {
    if (index < period - 1) {
      values.add(null);
      continue;
    }
    final slice = bars.sublist(index - period + 1, index + 1);
    final high = slice.map((bar) => bar.high).reduce(math.max);
    final low = slice.map((bar) => bar.low).reduce(math.min);
    values.add((high + low) / 2);
  }
  return values;
}

List<double?> _vwapValues(List<MarketChartBar> bars) {
  var totalVolume = 0.0;
  var totalPriceVolume = 0.0;
  return [
    for (final bar in bars)
      () {
        final typical = (bar.high + bar.low + bar.close) / 3;
        totalVolume += bar.volume;
        totalPriceVolume += typical * bar.volume;
        return totalVolume == 0 ? null : totalPriceVolume / totalVolume;
      }(),
  ];
}

List<double?> _macdHistogramValues(List<MarketChartBar> bars) {
  final closes = bars.map((bar) => bar.close).toList();
  final fast = _emaValues(closes, 12);
  final slow = _emaValues(closes, 26);
  final macd = <double?>[];
  for (var index = 0; index < closes.length; index += 1) {
    macd.add(
      fast[index] == null || slow[index] == null
          ? null
          : fast[index]! - slow[index]!,
    );
  }
  final signal = _emaNullableValues(macd, 9);
  return [
    for (var index = 0; index < macd.length; index += 1)
      macd[index] == null || signal[index] == null
          ? null
          : macd[index]! - signal[index]!,
  ];
}

List<double?> _obvValues(List<MarketChartBar> bars) {
  if (bars.isEmpty) return const [];
  final values = <double?>[0];
  var current = 0.0;
  for (var index = 1; index < bars.length; index += 1) {
    if (bars[index].close > bars[index - 1].close) {
      current += bars[index].volume;
    } else if (bars[index].close < bars[index - 1].close) {
      current -= bars[index].volume;
    }
    values.add(current);
  }
  return values;
}

List<double?> _emaValues(List<double> values, int period) {
  final output = List<double?>.filled(values.length, null);
  if (values.length < period) return output;
  var ema =
      values.take(period).fold<double>(0, (sum, value) => sum + value) / period;
  output[period - 1] = ema;
  final multiplier = 2 / (period + 1);
  for (var index = period; index < values.length; index += 1) {
    ema = (values[index] - ema) * multiplier + ema;
    output[index] = ema;
  }
  return output;
}

List<double?> _emaNullableValues(List<double?> values, int period) {
  final output = List<double?>.filled(values.length, null);
  final validIndexes = [
    for (var index = 0; index < values.length; index += 1)
      if (values[index] != null) index,
  ];
  if (validIndexes.length < period) return output;
  final seedIndexes = validIndexes.take(period).toList();
  var ema =
      seedIndexes.fold<double>(0, (sum, index) => sum + values[index]!) /
      period;
  output[seedIndexes.last] = ema;
  final multiplier = 2 / (period + 1);
  for (final index in validIndexes.skip(period)) {
    ema = (values[index]! - ema) * multiplier + ema;
    output[index] = ema;
  }
  return output;
}

void _paintLine({
  required Canvas canvas,
  required Rect rect,
  required List<double?> values,
  required double minValue,
  required double maxValue,
  required Paint paint,
  required CandlesticksViewport viewport,
}) {
  final path = Path();
  var hasPoint = false;
  for (var index = 0; index < values.length; index += 1) {
    final value = values[index];
    if (value == null || !value.isFinite) {
      hasPoint = false;
      continue;
    }
    final point = _chartPoint(
      rect: rect,
      index: index,
      count: values.length,
      value: value,
      minValue: minValue,
      maxValue: maxValue,
      viewport: viewport,
    );
    if (hasPoint) {
      path.lineTo(point.dx, point.dy);
    } else {
      path.moveTo(point.dx, point.dy);
      hasPoint = true;
    }
  }
  canvas.drawPath(path, paint);
}

void _paintBand({
  required Canvas canvas,
  required Rect rect,
  required List<double?> valuesA,
  required List<double?> valuesB,
  required double minValue,
  required double maxValue,
  required Color color,
  required CandlesticksViewport viewport,
}) {
  final upper = <Offset>[];
  final lower = <Offset>[];
  for (
    var index = 0;
    index < valuesA.length && index < valuesB.length;
    index += 1
  ) {
    final a = valuesA[index];
    final b = valuesB[index];
    if (a == null || b == null || !a.isFinite || !b.isFinite) continue;
    upper.add(
      _chartPoint(
        rect: rect,
        index: index,
        count: valuesA.length,
        value: a,
        minValue: minValue,
        maxValue: maxValue,
        viewport: viewport,
      ),
    );
    lower.add(
      _chartPoint(
        rect: rect,
        index: index,
        count: valuesA.length,
        value: b,
        minValue: minValue,
        maxValue: maxValue,
        viewport: viewport,
      ),
    );
  }
  if (upper.length < 2 || lower.length < 2) return;
  final path = Path()..moveTo(upper.first.dx, upper.first.dy);
  for (final point in upper.skip(1)) {
    path.lineTo(point.dx, point.dy);
  }
  for (final point in lower.reversed) {
    path.lineTo(point.dx, point.dy);
  }
  path.close();
  canvas.drawPath(path, Paint()..color = color);
}

void _paintHistogram(
  Canvas canvas,
  Rect rect,
  List<double?> values,
  Color color,
  CandlesticksViewport viewport,
) {
  final visibleRange = _visibleAscendingRange(
    count: values.length,
    viewport: viewport,
    chartWidth: rect.width,
  );
  final finite = values
      .sublist(visibleRange.start, visibleRange.end)
      .whereType<double>()
      .where((value) => value.isFinite);
  if (finite.isEmpty) return;
  final maxAbs = finite.map((value) => value.abs()).reduce(math.max);
  if (maxAbs == 0) return;
  final baseline = rect.center.dy;
  final width = viewport.candleWidth;
  final positive = Paint()..color = color.withValues(alpha: 0.86);
  final negative = Paint()
    ..color = AppColors.marketDown.withValues(alpha: 0.78);
  for (var index = 0; index < values.length; index += 1) {
    final value = values[index];
    if (value == null || !value.isFinite) continue;
    final x = _chartXForAscendingIndex(
      rect: rect,
      ascendingIndex: index,
      count: values.length,
      viewport: viewport,
    );
    final height = (value.abs() / maxAbs) * rect.height / 2;
    final top = value >= 0 ? baseline - height : baseline;
    canvas.drawRect(
      Rect.fromLTWH(x - width * 0.36, top, math.max(1, width * 0.72), height),
      value >= 0 ? positive : negative,
    );
  }
}

void _paintThreshold(
  Canvas canvas,
  Rect rect,
  double value,
  double minValue,
  double maxValue, {
  String? label,
}) {
  final y =
      rect.bottom - ((value - minValue) / (maxValue - minValue)) * rect.height;
  if (y < rect.top || y > rect.bottom) return;
  canvas.drawLine(
    Offset(rect.left, y),
    Offset(rect.right, y),
    Paint()
      ..color = AppColors.textMuted.withValues(alpha: 0.42)
      ..strokeWidth = 1,
  );
  if (label != null && label.isNotEmpty) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: AppColors.textMuted,
          fontSize: 8,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = (rect.right - painter.width - 2).clamp(rect.left, rect.right);
    final dy = (y - painter.height - 1).clamp(
      rect.top,
      rect.bottom - painter.height,
    );
    painter.paint(canvas, Offset(dx, dy));
  }
}

/// 0선(또는 지정한 y)에 얇은 기준선을 그립니다. 히스토그램 패널에서 씁니다.
void _paintZeroLine(Canvas canvas, Rect rect, double y, {String? label}) {
  canvas.drawLine(
    Offset(rect.left, y),
    Offset(rect.right, y),
    Paint()
      ..color = AppColors.textMuted.withValues(alpha: 0.32)
      ..strokeWidth = 1,
  );
  if (label != null && label.isNotEmpty) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: AppColors.textMuted,
          fontSize: 8,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset(rect.right - painter.width - 2, y - painter.height - 1),
    );
  }
}

/// 과열/과매도 구간을 반투명 음영으로 칠합니다.
void _paintZone(
  Canvas canvas,
  Rect rect,
  PanelZone zone,
  double minValue,
  double maxValue,
) {
  final lo = math.max(zone.from.isFinite ? zone.from : minValue, minValue);
  final hi = math.min(zone.to.isFinite ? zone.to : maxValue, maxValue);
  if (hi <= lo) return;
  double yFor(double value) =>
      rect.bottom - ((value - minValue) / (maxValue - minValue)) * rect.height;
  final zoneRect = Rect.fromLTRB(rect.left, yFor(hi), rect.right, yFor(lo));
  final base = zone.kind == PanelZoneKind.overbought
      ? AppColors.marketDown
      : AppColors.marketUp;
  canvas.drawRect(zoneRect, Paint()..color = base.withValues(alpha: 0.08));
}

Offset _chartPoint({
  required Rect rect,
  required int index,
  required int count,
  required double value,
  required double minValue,
  required double maxValue,
  required CandlesticksViewport viewport,
}) {
  final x = _chartXForAscendingIndex(
    rect: rect,
    ascendingIndex: index,
    count: count,
    viewport: viewport,
  );
  final y =
      rect.bottom - ((value - minValue) / (maxValue - minValue)) * rect.height;
  return Offset(x, y);
}

double _chartDrawingWidth(double controllerWidth, double fallbackWidth) {
  return marketChartDrawingWidth(
    controllerWidth: controllerWidth,
    fallbackWidth: fallbackWidth,
  );
}

@visibleForTesting
double marketChartDrawingWidth({
  required double controllerWidth,
  required double fallbackWidth,
}) {
  if (controllerWidth.isFinite && controllerWidth > 0) return controllerWidth;
  return math.max(0, fallbackWidth - _candlesticksPriceAxisWidth);
}

({int start, int end}) _visibleAscendingRange({
  required int count,
  required CandlesticksViewport viewport,
  required double chartWidth,
}) {
  if (count <= 0 || chartWidth <= 0 || viewport.candleWidth <= 0) {
    return (start: 0, end: 0);
  }
  final newestStart = viewport.firstVisibleCandleIndex.clamp(0, count - 1);
  final visibleCount = math.max(1, (chartWidth / viewport.candleWidth).ceil());
  final newestEnd = math.min(newestStart + visibleCount - 1, count - 1);
  final ascendingStart = (count - 1 - newestEnd).clamp(0, count);
  final ascendingEnd = (count - newestStart).clamp(0, count);
  return (start: ascendingStart, end: ascendingEnd);
}

double _chartXForAscendingIndex({
  required Rect rect,
  required int ascendingIndex,
  required int count,
  required CandlesticksViewport viewport,
}) {
  final newestFirstIndex = count - 1 - ascendingIndex;
  return marketChartXForCandle(
    newestFirstIndex: newestFirstIndex,
    scrollIndex: viewport.scrollIndex,
    candleWidth: viewport.candleWidth,
    chartWidth: rect.width,
  );
}

@visibleForTesting
double marketChartXForCandle({
  required int newestFirstIndex,
  required double scrollIndex,
  required double candleWidth,
  required double chartWidth,
}) {
  return chartWidth - ((newestFirstIndex - scrollIndex) + 0.5) * candleWidth;
}

final class _ChartSeries {
  const _ChartSeries({
    required this.values,
    required this.color,
    required this.strokeWidth,
    this.fillToValues,
  });

  final List<double?> values;
  final List<double?>? fillToValues;
  final Color color;
  final double strokeWidth;
}
