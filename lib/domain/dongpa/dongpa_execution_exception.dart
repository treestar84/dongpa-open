/// 동파 집행예외 원장(ADR-0008). 자전가드 매수 스킵·사용자 매도 실기 등
/// "계산상 일어났어야 했지만 실제로 집행되지 않은" 사실을 append-only로
/// 기록해 재시뮬레이션 입력으로 주입한다.
///
/// 이 레이어는 동파 수식(dongpa_calc/renewal/sell_logic)의 변경이 아니다 —
/// 집행 사실의 기록일 뿐이며, 기본 빈 목록이면 엔진 결과는 기존과 100%
/// 동일하다(capital_adjustment와 동일 관례, 골든 테스트로 고정).
library;

enum DongpaExecutionExceptionType { buySkipped, sellMissed }

class DongpaExecutionException {
  const DongpaExecutionException({
    required this.id,
    required this.type,
    required this.date,
    this.positionBuyDate,
    required this.reason,
    this.strategyId = 'dongpa_soxl',
  });

  /// 결정적 감사 키 — [buySkippedId]/[sellMissedId] 관례를 따르면 같은 사실의
  /// 재기록이 자연히 멱등(append no-op)이 된다.
  final String id;

  final DongpaExecutionExceptionType type;

  /// 액션이 누락된 거래일.
  final DateTime date;

  /// [DongpaExecutionExceptionType.sellMissed] 전용: 대상 포지션의 매수일.
  final DateTime? positionBuyDate;

  /// 감사용 출처('self_trade_guard' | 'manual' 등).
  final String reason;

  /// 동파 계열 전략 구분(dongpa_tqqq 확장 대비). 기본 'dongpa_soxl'.
  final String strategyId;

  /// `buyskip-<strategyId>-<date>` 결정적 id.
  static String buySkippedId(String strategyId, DateTime date) =>
      'buyskip-$strategyId-${_fmtDate(date)}';

  /// `sellmiss-<strategyId>-<buyDate>-<missedDate>` 결정적 id.
  static String sellMissedId(
    String strategyId,
    DateTime buyDate,
    DateTime missedDate,
  ) => 'sellmiss-$strategyId-${_fmtDate(buyDate)}-${_fmtDate(missedDate)}';

  /// 시각 성분을 버린 날짜 키(비교·Set 수록용).
  static DateTime dayKey(DateTime d) => DateTime(d.year, d.month, d.day);

  static String _fmtDate(DateTime d) {
    final key = dayKey(d);
    final m = key.month.toString().padLeft(2, '0');
    final day = key.day.toString().padLeft(2, '0');
    return '${key.year}-$m-$day';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'date': dayKey(date).toIso8601String(),
    if (positionBuyDate != null)
      'position_buy_date': dayKey(positionBuyDate!).toIso8601String(),
    'reason': reason,
    'strategy_id': strategyId,
  };

  /// 손상 레코드는 0/기본값으로 숨기지 않고 null을 반환한다(fail-closed —
  /// 예외를 조용히 다른 의미로 바꾸는 것보다 무시해 직전 원장을 유지하는
  /// 쪽이 보수적이다). 의미 검증(sellMissed의 positionBuyDate 필수, 미래
  /// 날짜 제외, 중복 id)은 [sanitizeExecutionExceptions]가 담당한다.
  static DongpaExecutionException? fromJson(Map<String, dynamic> j) {
    final id = j['id'] as String? ?? '';
    if (id.isEmpty) return null;

    final typeName = j['type'] as String?;
    final type = DongpaExecutionExceptionType.values
        .cast<DongpaExecutionExceptionType?>()
        .firstWhere((t) => t!.name == typeName, orElse: () => null);
    if (type == null) return null;

    final date = DateTime.tryParse(j['date'] as String? ?? '');
    if (date == null) return null;

    DateTime? positionBuyDate;
    final rawBuyDate = j['position_buy_date'];
    if (rawBuyDate != null) {
      positionBuyDate = DateTime.tryParse(rawBuyDate as String? ?? '');
      if (positionBuyDate == null) return null;
    }

    return DongpaExecutionException(
      id: id,
      type: type,
      date: dayKey(date),
      positionBuyDate: positionBuyDate == null
          ? null
          : dayKey(positionBuyDate),
      reason: j['reason'] as String? ?? '',
      strategyId: j['strategy_id'] as String? ?? 'dongpa_soxl',
    );
  }
}

/// 시뮬레이터 소비 전 정리. fail-closed 규칙:
/// - 손상값 제외 — 빈 id, `sellMissed`인데 [DongpaExecutionException.positionBuyDate]
///   가 null인 레코드, 상식 밖 날짜(2000년 이전 — 파싱 실패 sentinel 방어).
/// - [today]가 주어지면 미래 날짜 기록 제외(단 '오늘' 기록은 허용).
/// - id 중복은 **첫 기록이 이긴다**(append-only 원장의 최초 사실 우선).
/// - 날짜 오름차순(동일 날짜는 id 순) 정렬로 결정론을 보장한다.
List<DongpaExecutionException> sanitizeExecutionExceptions(
  List<DongpaExecutionException> exceptions, {
  DateTime? today,
}) {
  final todayKey = today == null ? null : DongpaExecutionException.dayKey(today);
  final seenIds = <String>{};
  final valid = <DongpaExecutionException>[];
  for (final e in exceptions) {
    if (e.id.isEmpty) continue;
    if (e.type == DongpaExecutionExceptionType.sellMissed &&
        e.positionBuyDate == null) {
      continue;
    }
    final dateKey = DongpaExecutionException.dayKey(e.date);
    if (dateKey.year < 2000) continue;
    if (todayKey != null && dateKey.isAfter(todayKey)) continue;
    if (!seenIds.add(e.id)) continue;
    valid.add(e);
  }
  valid.sort((a, b) {
    final byDate = a.date.compareTo(b.date);
    return byDate != 0 ? byDate : a.id.compareTo(b.id);
  });
  return valid;
}
