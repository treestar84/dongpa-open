import '../../domain/performance/daily_performance.dart';

String performanceEvidenceLabel(DailyPerformance record) {
  final phase = switch (record.phase) {
    PerformancePhase.beforeClose => '마감 전 · 직전 거래일 종가',
    PerformancePhase.afterClose => '마감 후 · 당일 종가',
    null => null,
  };
  final price = record.priceDate;
  final date = '미국 계산일 ${record.date}';
  if (price == null || phase == null) return '$date · 가격 근거 미기록';
  return '$date\n가격 기준일 $price · $phase';
}
