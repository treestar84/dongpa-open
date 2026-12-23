/// 모듈 G — ReflectionStore 순수 함수 레이어.
///
/// [buildSeasonReflections]는 기존 `simulate()`가 만든 [SimRow] 시퀀스만 읽고
/// (호출만, 엔진 무변경), 종결된 시즌 구간을 분리해 통계·회고문을 만든다.
library;

import '../dongpa/dongpa_config.dart';
import '../dongpa/dongpa_types.dart';
import '../regime/regime_models.dart';
import 'reflection_models.dart';

/// [rows]를 [SimRow.season] 전환 기준으로 시즌 구간을 분리하고, **종결된
/// 시즌만** [SeasonReflection]으로 만들어 반환한다.
///
/// 종결 판정: `SimRow.season`은 진입 웨이브 카운터라 보유 0 복귀 후 재진입할
/// 때만 증가한다(dongpa_types.dart의 SimRow.season 문서 참조). 즉 `rows`를
/// season 값으로 연속 구간 그룹핑했을 때, 그룹이 2개 이상이면 마지막 그룹을
/// 제외한 나머지는 이미 "다음 시즌이 시작됨"이 관측됐으므로 종결로 확정할 수
/// 있다. 마지막 그룹은 아직 다음 시즌 전환이 관측되지 않았으므로(보유가 0으로
/// 돌아갔더라도 재진입 여부를 모름) 항상 제외한다 — 미종결 시즌 제외 규칙.
///
/// [regimeBySeasonStart]는 시즌 번호 → 그 시즌 시작 시점의 [RegimeDecision]
/// 맵. 없으면 해당 시즌의 [SeasonReflection.regimeAtStart]는 null이다.
List<SeasonReflection> buildSeasonReflections({
  required List<SimRow> rows,
  required DongpaConfig config,
  required List<(DateTime, double)> benchmarkPrices,
  Map<int, RegimeDecision>? regimeBySeasonStart,
}) {
  if (rows.isEmpty) return const [];

  final groups = <List<SimRow>>[];
  List<SimRow>? current;
  int? currentSeason;
  for (final row in rows) {
    if (currentSeason == null || row.season != currentSeason) {
      current = [row];
      groups.add(current);
      currentSeason = row.season;
    } else {
      current!.add(row);
    }
  }

  // 마지막 그룹은 미종결 시즌이므로 제외.
  if (groups.length <= 1) return const [];
  final closedGroups = groups.sublist(0, groups.length - 1);

  final sortedBenchmark = List<(DateTime, double)>.from(benchmarkPrices)
    ..sort((a, b) => a.$1.compareTo(b.$1));

  final result = <SeasonReflection>[];
  for (final group in closedGroups) {
    final seasonNo = group.first.season;
    final span = DateRange(start: group.first.date, end: group.last.date);

    var realizedPnl = 0.0;
    var stopLossCount = 0;
    var peak = double.negativeInfinity;
    var worstDrawdown = 0.0;
    for (final row in group) {
      if (row.realizedPnl != null) realizedPnl += row.realizedPnl!;
      if (_isStopLossExit(row)) stopLossCount++;

      final assets = row.totalAssets;
      if (assets > peak) peak = assets;
      if (peak > 0) {
        final drawdown = (peak - assets) / peak;
        if (drawdown > worstDrawdown) worstDrawdown = drawdown;
      }
    }

    final startCapital = group.first.capital;
    final startPrice = _priceAt(sortedBenchmark, span.start);
    final endPrice = _priceAt(sortedBenchmark, span.end);
    double benchmarkPnl = 0.0;
    if (startPrice != null && endPrice != null && startPrice != 0) {
      final buyHoldReturn = (endPrice - startPrice) / startPrice;
      benchmarkPnl = buyHoldReturn * startCapital;
    }
    final alpha = realizedPnl - benchmarkPnl;

    final draft = SeasonReflection(
      seasonNo: seasonNo,
      span: span,
      configUsed: config,
      regimeAtStart: regimeBySeasonStart?[seasonNo],
      realizedPnl: realizedPnl,
      benchmarkPnl: benchmarkPnl,
      alpha: alpha,
      stopLossCount: stopLossCount,
      worstDrawdown: worstDrawdown,
      note: '',
    );
    result.add(draft.copyWith(note: buildReflectionNote(draft)));
  }
  return result;
}

/// 한 [SimRow]가 손절(hold-days 강제청산)로 체결됐는지 판정한다.
///
/// `stopLossDate`는 매수 즉시 계산되는 "이 날짜까지 강제청산" 예정일이라
/// 체결 여부와 무관하게 거의 모든 필드 매수 행에 값이 채워진다(신뢰 불가).
/// 반면 정상 목표가(LOC) 체결은 `stopLossDate` **이전** 날짜에서만 발생하도록
/// 시뮬레이터가 강제하므로(`findSellDate`, dongpa_sell_logic.dart:53-75),
/// `sellDate == stopLossDate`인 경우만 "목표가를 못 채워 강제청산됐다"는
/// 뜻이 되어 손절로 확정할 수 있다. 가격 비교(`sellFillPrice >= sellTargetPrice`)는
/// 강제청산일에도 우연히 목표가 이상일 수 있어 판별 기준으로 쓰지 않는다.
bool _isStopLossExit(SimRow row) =>
    row.sellDate != null &&
    row.stopLossDate != null &&
    row.sellDate == row.stopLossDate;

/// [prices]에서 [date] 이전(포함)의 가장 최근 가격을 찾는다. 없으면
/// [date] 이후 가장 가까운 가격으로 대체한다(구간 시작 이전 상장/데이터
/// 공백 대응). [prices]가 비어 있으면 null.
double? _priceAt(List<(DateTime, double)> prices, DateTime date) {
  if (prices.isEmpty) return null;
  double? onOrBefore;
  for (final (d, p) in prices) {
    if (!d.isAfter(date)) {
      onOrBefore = p;
    } else if (onOrBefore == null) {
      return p; // date 이전 데이터가 전혀 없음 — 가장 가까운 이후값 사용
    } else {
      break;
    }
  }
  return onOrBefore;
}

/// [r]의 결정론적 1문단 한국어 요약. 방어적 해명 문구 없음(ADR-0001) —
/// 라벨·숫자로 전달되는 사실만 나열한다.
String buildReflectionNote(SeasonReflection r) {
  final start = _monthDay(r.span.start);
  final end = _monthDay(r.span.end);
  final drawdownPct = (r.worstDrawdown * 100).toStringAsFixed(1);
  return '시즌 ${r.seasonNo} ($start~$end): 실현 ${_money(r.realizedPnl)}, '
      'B&H 대비 α ${_money(r.alpha)}, 손절 ${r.stopLossCount}회, '
      '최대낙폭 $drawdownPct%.';
}

String _monthDay(DateTime d) =>
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _money(double v) {
  final sign = v < 0 ? '−' : '+'; // U+2212 MINUS SIGN
  return '$sign\$${v.abs().toStringAsFixed(0)}';
}

/// [history] 중 [current]와 유사한 시즌을 찾는다. 유사도 = [RegimeLevel]
/// 일치(필수 — 다른 레벨은 후보에서 제외) + netScore 차 오름차순(작을수록
/// 유사). `regimeAtStart`가 없는 시즌은 비교 불가하므로 후보에서 제외한다.
List<SeasonReflection> findSimilarSeasons({
  required RegimeDecision current,
  required List<SeasonReflection> history,
  int limit = 3,
}) {
  final candidates = history
      .where((s) => s.regimeAtStart?.level == current.level)
      .toList()
    ..sort((a, b) {
      final da = (a.regimeAtStart!.netScore - current.netScore).abs();
      final db = (b.regimeAtStart!.netScore - current.netScore).abs();
      return da.compareTo(db);
    });
  return candidates.take(limit).toList();
}
