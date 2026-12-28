/// 모듈 F(일부) — 일별 자산/손익 스냅샷 데이터 모델.
///
/// 계산 로직(lib/data/dongpa/, lib/domain/indicators/)에는 개입하지 않는다 —
/// 이미 계산된 하루치 결과를 그대로 받아 시계열로 적재하는 순수 기록용
/// 모델이다.
library;

/// Missing metadata belongs to a legacy row. It is never inferred from the
/// trading date alone.
enum PerformancePhase { beforeClose, afterClose }

/// 하루치 증권사별 SOXL 모의 성과 기록.
class DailyPerformance {
  const DailyPerformance({
    required this.date,
    this.priceDate,
    this.phase,
    required this.totalAssets,
    required this.cashBalance,
    required this.holdingQty,
    required this.realizedPnlToDate,
    required this.unrealizedPnl,
    required this.drawdownRate,
  });

  /// yyyy-MM-dd. 하루에 한 건만 존재해야 하며 [date]가 upsert 키다.
  final String date;
  final String? priceDate;
  final PerformancePhase? phase;

  bool get hasValidFigures =>
      totalAssets.isFinite &&
      totalAssets > 0 &&
      cashBalance.isFinite &&
      cashBalance >= 0 &&
      holdingQty >= 0 &&
      realizedPnlToDate.isFinite &&
      unrealizedPnl.isFinite &&
      drawdownRate.isFinite;

  final double totalAssets;
  final double cashBalance;
  final int holdingQty;
  final double realizedPnlToDate;
  final double unrealizedPnl;

  /// 이 시점까지의 자산 고점 대비 낙폭. 0(고점) ~ 음수(낙폭) 방향.
  final double drawdownRate;

  DailyPerformance copyWith({
    String? date,
    String? priceDate,
    PerformancePhase? phase,
    double? totalAssets,
    double? cashBalance,
    int? holdingQty,
    double? realizedPnlToDate,
    double? unrealizedPnl,
    double? drawdownRate,
  }) {
    return DailyPerformance(
      date: date ?? this.date,
      priceDate: priceDate ?? this.priceDate,
      phase: phase ?? this.phase,
      totalAssets: totalAssets ?? this.totalAssets,
      cashBalance: cashBalance ?? this.cashBalance,
      holdingQty: holdingQty ?? this.holdingQty,
      realizedPnlToDate: realizedPnlToDate ?? this.realizedPnlToDate,
      unrealizedPnl: unrealizedPnl ?? this.unrealizedPnl,
      drawdownRate: drawdownRate ?? this.drawdownRate,
    );
  }

  factory DailyPerformance.fromJson(Map<String, dynamic> json) {
    return DailyPerformance(
      date: json['date'] as String? ?? '',
      priceDate: json['priceDate'] as String?,
      phase: json['phase'] == null
          ? null
          : PerformancePhase.values.byName(json['phase'] as String),
      totalAssets: (json['totalAssets'] as num?)?.toDouble() ?? 0,
      cashBalance: (json['cashBalance'] as num?)?.toDouble() ?? 0,
      holdingQty: (json['holdingQty'] as num?)?.toInt() ?? 0,
      realizedPnlToDate: (json['realizedPnlToDate'] as num?)?.toDouble() ?? 0,
      unrealizedPnl: (json['unrealizedPnl'] as num?)?.toDouble() ?? 0,
      drawdownRate: (json['drawdownRate'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'date': date,
    if (priceDate != null) 'priceDate': priceDate,
    if (phase != null) 'phase': phase!.name,
    'totalAssets': totalAssets,
    'cashBalance': cashBalance,
    'holdingQty': holdingQty,
    'realizedPnlToDate': realizedPnlToDate,
    'unrealizedPnl': unrealizedPnl,
    'drawdownRate': drawdownRate,
  };
}
