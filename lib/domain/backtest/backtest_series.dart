// 전략 불문 공용 백테스트 시계열 모델. 각 시뮬레이터(동파/돌파)의 원본 출력을
// 어댑터로 변환해 `backtest_stats.dart`의 `computeStatsFromSeries`가 전략에
// 무관하게 소비할 수 있게 한다 — 시뮬레이터(lib/data/dongpa/,
// lib/data/breakout/)는 호출만 하고 절대 수정하지 않는다.
import '../breakout/breakout_types.dart';
import '../dongpa/dongpa_config.dart' show DongpaMode;
import '../dongpa/dongpa_types.dart';
import '../dongpa_v2/dongpa_v2_types.dart';

/// 자산 곡선 한 점.
class EquityPoint {
  const EquityPoint({required this.date, required this.equity});

  final DateTime date;
  final double equity;
}

/// 트레이드(라운드트립) 한 건. [exitDate]가 null이면 구간 종료 시점까지
/// 미청산 상태로 남은 포지션을 뜻한다.
class TradeRecord {
  const TradeRecord({
    required this.entryDate,
    required this.entryPrice,
    required this.qty,
    this.exitDate,
    this.exitPrice,
    this.pnl,
    this.holdingDays,
    this.scheduledExitDate,
    required this.tag,
  });

  final DateTime entryDate;
  final double entryPrice;
  final int qty;

  /// 미청산이면 null.
  final DateTime? exitDate;

  /// 미청산이면 null.
  final double? exitPrice;

  /// 수수료 차감 실현손익. 미청산이면 null.
  final double? pnl;

  /// 캘린더일 기준 보유일수. 미청산이면 null.
  final int? holdingDays;

  /// 구간 종료 시점에 아직 미청산인 경우에도 예정된 강제청산일을 보존한다.
  final DateTime? scheduledExitDate;

  /// 표시용 태그. 동파는 'SF'(안전)/'AG'(공격), 돌파는 'breakout'.
  final String tag;
}

/// 최초 투자금 이후 계좌 밖에서 들어오거나 나간 현금흐름.
class BacktestCashFlow {
  const BacktestCashFlow({
    required this.date,
    this.contribution = 0,
    this.withdrawal = 0,
  });

  final DateTime date;
  final double contribution;
  final double withdrawal;
}

/// 전략 불문 공용 백테스트 시계열. 어댑터([seriesFromSimRows],
/// [seriesFromBreakoutRows])로 각 시뮬레이터 출력에서 변환한다.
class BacktestSeries {
  const BacktestSeries({
    required this.equity,
    required this.trades,
    required this.barsInPosition,
    this.cashFlows = const [],
  });

  /// 날짜 오름차순.
  final List<EquityPoint> equity;

  /// 진입일 오름차순.
  final List<TradeRecord> trades;

  /// 보유수량>0 이었던 bar 수(노출시간 계산용).
  final int barsInPosition;

  /// 외부 입금과 출금. 투자 성과와 계좌 잔액을 분리해 계산하는 데 사용한다.
  final List<BacktestCashFlow> cashFlows;
}

/// 첫 실제 전략 봉 직전의 초기자본 기준점을 추가한다.
///
/// 기준점은 수익률·낙폭 계산에는 포함되지만 실제 시뮬레이션 봉은 아니므로
/// 노출시간 분모는 호출자가 원래 행 수를 별도로 넘겨야 한다.
BacktestSeries prependInitialEquityPoint(
  BacktestSeries series, {
  required DateTime date,
  required double initialCapital,
}) {
  if (series.equity.isEmpty) return series;
  final first = series.equity.first;
  if (date.isAfter(first.date) || date == first.date) {
    throw ArgumentError.value(date, 'date', '초기자본 기준점은 첫 전략 봉보다 앞서야 합니다');
  }
  return BacktestSeries(
    equity: [
      EquityPoint(date: date, equity: initialCapital),
      ...series.equity,
    ],
    trades: series.trades,
    barsInPosition: series.barsInPosition,
    cashFlows: series.cashFlows,
  );
}

/// 외부 입금은 빼고 출금은 더한 투자자 총자산 곡선을 만든다.
BacktestSeries wealthAdjustedSeries(BacktestSeries series) {
  if (series.equity.isEmpty || series.cashFlows.isEmpty) return series;
  final flows = series.cashFlows.toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  var flowIndex = 0;
  var contributions = 0.0;
  var withdrawals = 0.0;
  final equity = <EquityPoint>[];
  for (final point in series.equity) {
    while (flowIndex < flows.length &&
        !flows[flowIndex].date.isAfter(point.date)) {
      contributions += flows[flowIndex].contribution;
      withdrawals += flows[flowIndex].withdrawal;
      flowIndex++;
    }
    equity.add(
      EquityPoint(
        date: point.date,
        equity: point.equity + withdrawals - contributions,
      ),
    );
  }
  return BacktestSeries(
    equity: equity,
    trades: series.trades,
    barsInPosition: series.barsInPosition,
    cashFlows: series.cashFlows,
  );
}

/// 동파 [SimRow] 시계열 → [BacktestSeries]. equity는 (date, totalAssets).
/// 트레이드는 `buyFillPrice != null`인 행(진입 행)에서 구성한다 — 동파
/// 엔진은 매도일을 매수 시점에 이미 확정해 같은 행에 sellDate/sellFillPrice/
/// realizedPnl을 함께 싣는다(dongpa_simulator.dart의 `findSellDate` 호출부
/// 참조, 룩어헤드 아님 — 엔진 고유 설계). `realizedPnl != null`인데
/// `buyFillPrice`가 비어있는 행(구 경로 테스트의 합성 픽스처 등)도 통계
/// 동치성을 위해 트레이드로 포함한다.
BacktestSeries seriesFromSimRows(List<SimRow> rows) {
  final equity = [
    for (final r in rows) EquityPoint(date: r.date, equity: r.totalAssets),
  ];

  final trades = <TradeRecord>[];
  for (final r in rows) {
    final buyFillPrice = r.buyFillPrice;
    if (buyFillPrice == null && r.realizedPnl == null) continue;
    final entryDate = r.date;
    final exitDate = r.sellDate;
    final holdingDays = exitDate?.difference(entryDate).inDays;
    trades.add(
      TradeRecord(
        entryDate: entryDate,
        entryPrice: buyFillPrice ?? 0.0,
        qty: r.buyQty ?? 0,
        exitDate: exitDate,
        exitPrice: r.sellFillPrice,
        pnl: r.realizedPnl,
        holdingDays: holdingDays,
        scheduledExitDate: r.stopLossDate,
        tag: r.mode == DongpaMode.safe ? 'SF' : 'AG',
      ),
    );
  }

  final barsInPosition = rows.where((r) => r.holdingQty > 0).length;

  return BacktestSeries(
    equity: equity,
    trades: trades,
    barsInPosition: barsInPosition,
  );
}

/// 동파 V2 상태를 공용 백테스트 시계열로 변환한다.
BacktestSeries seriesFromDongpaV2State(DongpaV2State state) {
  final equity = [
    for (final row in state.rows)
      EquityPoint(date: row.date, equity: row.totalAssets.toDouble()),
  ];
  final trades = [
    for (final position in state.positions)
      TradeRecord(
        entryDate: position.buyDate,
        entryPrice: position.buyFillPrice.toDouble(),
        qty: position.qty,
        exitDate: position.sellDate,
        exitPrice: position.sellFillPrice?.toDouble(),
        pnl: position.realizedPnl?.toDouble(),
        holdingDays: position.sellDate?.difference(position.buyDate).inDays,
        scheduledExitDate: position.stopLossDate,
        tag: position.mode == DongpaV2Mode.safe ? 'SF' : 'AG',
      ),
  ];
  final cashFlows = [
    for (final row in state.rows)
      if (row.seedIncrease.toDouble() != 0 ||
          row.totalWithdrawal.toDouble() != 0)
        BacktestCashFlow(
          date: row.date,
          contribution: row.seedIncrease.toDouble(),
          withdrawal: row.totalWithdrawal.toDouble(),
        ),
  ];
  return BacktestSeries(
    equity: equity,
    trades: trades,
    barsInPosition: state.rows.where((row) => row.holdingQty > 0).length,
    cashFlows: cashFlows,
  );
}

/// 돌파매매 [BreakoutSimRow] 시계열 → [BacktestSeries]. equity는 이미
/// 자산곡선(totalAssets)을 담고 있어 그대로 매핑한다.
///
/// 돌파 엔진은 피라미딩(같은 라운드트립 안에서 유닛 추가)을 허용하므로,
/// 트레이드는 개별 체결이 아니라 "무포지션→포지션" 진입부터 "포지션→무포지션"
/// 청산까지의 라운드트립 단위로 구성한다. 진입가는 각 유닛 체결가의
/// 수량가중평균, 수량은 라운드트립 누적 수량이다. 구간 종료 시점까지
/// 미청산이면 exitDate 등은 null로 남긴다.
BacktestSeries seriesFromBreakoutRows(List<BreakoutSimRow> rows) {
  final equity = [
    for (final r in rows) EquityPoint(date: r.date, equity: r.totalAssets),
  ];

  final trades = <TradeRecord>[];

  DateTime? entryDate;
  double entryCostBasis = 0; // 체결가*수량 누적(가중평균 분자)
  int entryQty = 0;

  for (final r in rows) {
    final fillQty = r.fillQty;
    final fillPrice = r.fillPrice;
    if (fillQty == null || fillPrice == null) continue;

    if (fillQty > 0) {
      // 진입 또는 피라미딩 체결.
      entryDate ??= r.date;
      entryCostBasis += fillPrice * fillQty;
      entryQty += fillQty;
    } else if (fillQty < 0 && entryDate != null) {
      // 전량 청산(엔진은 항상 전량 매도).
      final avgEntryPrice = entryQty == 0 ? 0.0 : entryCostBasis / entryQty;
      trades.add(
        TradeRecord(
          entryDate: entryDate,
          entryPrice: avgEntryPrice,
          qty: entryQty,
          exitDate: r.date,
          exitPrice: fillPrice,
          pnl: r.realizedPnl,
          holdingDays: r.date.difference(entryDate).inDays,
          tag: 'breakout',
        ),
      );
      entryDate = null;
      entryCostBasis = 0;
      entryQty = 0;
    }
  }

  // 구간 종료 시점까지 청산되지 않은 포지션.
  if (entryDate != null) {
    final avgEntryPrice = entryQty == 0 ? 0.0 : entryCostBasis / entryQty;
    trades.add(
      TradeRecord(
        entryDate: entryDate,
        entryPrice: avgEntryPrice,
        qty: entryQty,
        tag: 'breakout',
      ),
    );
  }

  final barsInPosition = rows.where((r) => r.holdingQty > 0).length;

  return BacktestSeries(
    equity: equity,
    trades: trades,
    barsInPosition: barsInPosition,
  );
}
