// 백테스트 검증 패널(모듈 E). 통계 검증 3종(순열검정·부트스트랩 CI·워크포워드)
// 과 리스크 X-ray를 조밀하게 렌더한다. 모든 값은 report-only이며 표본이
// 부족한 필드는 0이 아니라 '표본 부족'으로 표시한다(근거 없는 수치 금지).
import 'package:flutter/material.dart';

import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/backtest/backtest_validation.dart';
import '../../domain/backtest/risk_xray.dart';
import '../theme/colors.dart';
import '../widgets/metric_sentiment.dart';

/// 검증 결과 4종 중 하나라도 있으면 렌더한다. 전부 없으면(짧은 백테스트)
/// 빈 섹션 대신 아무것도 그리지 않는다.
class ValidationPanel extends StatelessWidget {
  const ValidationPanel({super.key, required this.result});

  final BacktestRunResult result;

  bool get _hasAny =>
      result.permutation != null ||
      result.bootstrapSharpe != null ||
      result.walkForward != null ||
      result.riskXray != null;

  @override
  Widget build(BuildContext context) {
    if (!_hasAny) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('backtest-lab-validation-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '통계 검증',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        _PermutationRow(result: result.permutation),
        const SizedBox(height: 8),
        _BootstrapRow(result: result.bootstrapSharpe),
        const SizedBox(height: 8),
        _WalkForwardRow(result: result.walkForward),
        const SizedBox(height: 12),
        _RiskXraySection(result: result.riskXray),
      ],
    );
  }
}

const _labelStyle = TextStyle(color: AppColors.textMuted, fontSize: 11);
const _valueStyle = TextStyle(
  color: AppColors.textPrimary,
  fontSize: 12,
  fontWeight: FontWeight.w700,
  fontFeatures: [FontFeature.tabularFigures()],
);
const _insufficient = Text(
  '표본 부족',
  style: TextStyle(color: AppColors.textMuted, fontSize: 12),
);

class _PermutationRow extends StatelessWidget {
  const _PermutationRow({required this.result});

  final PermutationTestResult? result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(width: 110, child: Text('순열검정 p', style: _labelStyle)),
        Expanded(
          child: r == null
              ? _insufficient
              : Text(
                  '${r.pValue.toStringAsFixed(3)}  ·  ${r.permutations}회',
                  style: _valueStyle.copyWith(
                    color: metricValueColor(
                      MetricKind.permutationPValue,
                      r.pValue,
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _BootstrapRow extends StatelessWidget {
  const _BootstrapRow({required this.result});

  final BootstrapSharpeResult? result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(
          width: 110,
          child: Text('부트스트랩 샤프', style: _labelStyle),
        ),
        Expanded(
          child: r == null
              ? _insufficient
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _CiRangeBar(
                      low: r.ci95Low,
                      high: r.ci95High,
                      observed: r.observedSharpe,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '95% CI ${r.ci95Low.toStringAsFixed(2)} ~ '
                      '${r.ci95High.toStringAsFixed(2)}  ·  '
                      '양수확률 ${(r.probPositive * 100).toStringAsFixed(0)}%',
                      style: _valueStyle.copyWith(
                        fontSize: 11,
                        color: metricValueColor(
                          MetricKind.probPositive,
                          r.probPositive,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// 부트스트랩 95% CI를 수평 레인지 바로 시각화한다. 도메인은 [low]/[high]/
/// [observed]/0을 모두 포함하도록 잡고, 채운 구간은 CI, 세로 마커는 관측 샤프,
/// 옅은 세로선은 0 기준선이다. 차트 라이브러리 없이 Stack으로만 그린다.
class _CiRangeBar extends StatelessWidget {
  const _CiRangeBar({
    required this.low,
    required this.high,
    required this.observed,
  });

  final double low;
  final double high;
  final double observed;

  @override
  Widget build(BuildContext context) {
    final values = [low, high, observed, 0.0];
    var domainMin = values.reduce((a, b) => a < b ? a : b);
    var domainMax = values.reduce((a, b) => a > b ? a : b);
    final span = domainMax - domainMin;
    final pad = span.abs() < 1e-9 ? 1.0 : span * 0.1;
    domainMin -= pad;
    domainMax += pad;
    final range = domainMax - domainMin;

    double frac(double v) => range <= 0 ? 0.5 : (v - domainMin) / range;

    return SizedBox(
      height: 18,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final lowX = frac(low) * w;
          final highX = frac(high) * w;
          final obsX = frac(observed) * w;
          final zeroX = frac(0.0) * w;
          return Stack(
            children: [
              // 트랙
              Positioned(
                left: 0,
                right: 0,
                top: 8,
                child: Container(height: 2, color: AppColors.border),
              ),
              // CI 구간
              Positioned(
                left: lowX,
                top: 6,
                child: Container(
                  width: (highX - lowX).clamp(1.0, w),
                  height: 6,
                  decoration: BoxDecoration(
                    color: AppColors.info.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              // 0 기준선
              Positioned(
                left: zeroX.clamp(0.0, w - 1),
                top: 2,
                child: Container(
                  width: 1,
                  height: 14,
                  color: AppColors.textMuted.withValues(alpha: 0.6),
                ),
              ),
              // 관측 샤프 마커
              Positioned(
                left: (obsX - 1).clamp(0.0, w - 2),
                top: 0,
                child: Container(
                  width: 2,
                  height: 18,
                  color: AppColors.accentLight,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _WalkForwardRow extends StatelessWidget {
  const _WalkForwardRow({required this.result});

  final WalkForwardResult? result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(width: 110, child: Text('워크포워드', style: _labelStyle)),
        Expanded(
          child: r == null
              ? _insufficient
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final s in r.segmentSharpes)
                          Text(
                            s.toStringAsFixed(2),
                            style: _valueStyle.copyWith(
                              fontSize: 11,
                              color: s > 0
                                  ? AppColors.positive
                                  : (s < 0
                                        ? AppColors.negative
                                        : AppColors.textPrimary),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '구간 ${r.segments}개  ·  일관성 '
                      '${(r.consistencyRate * 100).toStringAsFixed(0)}%',
                      style: _valueStyle.copyWith(
                        fontSize: 11,
                        color: metricValueColor(
                          MetricKind.consistencyRate,
                          r.consistencyRate,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _RiskXraySection extends StatelessWidget {
  const _RiskXraySection({required this.result});

  final RiskXrayResult? result;

  @override
  Widget build(BuildContext context) {
    final r = result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '리스크 X-ray',
          style: TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        if (r == null)
          _insufficient
        else
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              _XrayItem(label: 'VaR 95', value: _pct(r.var95)),
              _XrayItem(label: 'VaR 99', value: _pct(r.var99)),
              _XrayItem(label: 'ES 95', value: _pct(r.es95)),
              _XrayItem(label: 'ES 99', value: _pct(r.es99)),
              _XrayItem(label: '하방편차', value: _pct(r.downsideDeviation)),
              _XrayItem(label: '연변동성', value: _pct(r.annualVolatility)),
              _XrayItem(
                label: '연간 거래빈도',
                value: '${r.tradesPerYear.toStringAsFixed(1)}회',
              ),
            ],
          ),
      ],
    );
  }
}

class _XrayItem extends StatelessWidget {
  const _XrayItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: _labelStyle),
        Text(value, style: _valueStyle),
      ],
    );
  }
}

String _pct(double v) {
  if (!v.isFinite) return v > 0 ? '∞' : '-∞';
  return '${(v * 100).toStringAsFixed(2)}%';
}
