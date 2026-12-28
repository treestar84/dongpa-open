import '../../core/trading_date.dart';
import '../../domain/backtest/backtest_data_contract.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/nyse/nyse_calendar_store.dart';
import 'us_equity_calendar.dart';

DateTime normalizeBacktestDate(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// 공식 미국 현물시장 달력상 휴장인 평일만 반환한다.
///
/// 가격에서 빠진 평일을 휴장으로 추정하지 않는다. 누락된 정상 거래일은
/// [preflightBacktestData]가 차단하고, 이 Set은 백테스트 전용으로 기존
/// `simulate()`의 holidays 인자에 주입한다.
Set<DateTime> buildObservedClosedWeekdays(List<(DateTime, double)> prices) {
  if (prices.length < 2) return <DateTime>{};
  return UsEquityBacktestCalendar.closedWeekdaysBetween(
    normalizeBacktestDate(prices.first.$1),
    normalizeBacktestDate(prices.last.$1),
  );
}

/// 가격을 검증하고 백테스트에 실제로 사용될 범위를 계산한다.
/// [now] is an ET wall-clock value. Session labels are civil dates.
///
/// 성공 여부와 무관하게 가능한 범위 정보를 반환하려면 입력에 적어도 한 봉이
/// 필요하다. 빈 입력은 [ArgumentError]로 처리한다.
BacktestDataCoverage preflightBacktestData({
  required List<(DateTime, double)> prices,
  required DateTime requestedStart,
  DateTime? requestedEnd,
  required int requiredWarmupBars,
  required DateTime now,
  List<WeekMode>? weekModes,
  bool requireWeekModes = false,
  DateTime? fetchedAtUtc,
  List<BacktestDataIssue> additionalIssues = const [],
  BacktestDataValidationPolicy policy = BacktestDataValidationPolicy.strict,
}) {
  if (prices.isEmpty) {
    throw ArgumentError.value(prices, 'prices', '가격 데이터가 없습니다');
  }
  final issues = <BacktestDataIssue>[...additionalIssues];
  final normalized = <(DateTime, double)>[];
  DateTime? previous;
  for (final (rawDate, close) in prices) {
    final date = normalizeBacktestDate(rawDate);
    if (!close.isFinite || close <= 0) {
      issues.add(
        const BacktestDataIssue(
          code: 'INVALID_PRICE',
          severity: BacktestIssueSeverity.blocking,
          message: '가격은 유한한 양수여야 합니다.',
        ),
      );
    }
    if (previous != null && !date.isAfter(previous)) {
      issues.add(
        const BacktestDataIssue(
          code: 'INVALID_PRICE',
          severity: BacktestIssueSeverity.blocking,
          message: '가격 날짜는 중복 없이 오름차순이어야 합니다.',
        ),
      );
    }
    previous = date;
    normalized.add((date, close));
  }

  final start = normalizeBacktestDate(requestedStart);
  final end = requestedEnd == null ? null : normalizeBacktestDate(requestedEnd);
  final today = normalizeBacktestDate(now);
  if (end != null && start.isAfter(end)) {
    issues.add(
      const BacktestDataIssue(
        code: 'INVALID_RANGE',
        severity: BacktestIssueSeverity.blocking,
        message: '시작일은 종료일보다 늦을 수 없습니다.',
      ),
    );
  }
  if (end != null && end.isAfter(today)) {
    issues.add(
      const BacktestDataIssue(
        code: 'FUTURE_END',
        severity: BacktestIssueSeverity.blocking,
        message: '미래 종료일은 백테스트할 수 없습니다.',
      ),
    );
  }

  final availableStart = normalized.first.$1;
  final availableEnd = normalized.last.$1;
  if (policy.rejectFuturePriceBars && availableEnd.isAfter(today)) {
    issues.add(
      BacktestDataIssue(
        code: 'FUTURE_PRICE_BARS',
        severity: BacktestIssueSeverity.blocking,
        message:
            '현재 날짜 이후의 가격 봉이 포함되었습니다: ${_dateList([for (final (date, _) in normalized)
              if (date.isAfter(today)) date])}',
      ),
    );
  }
  if (start.isBefore(availableStart)) {
    issues.add(
      const BacktestDataIssue(
        code: 'START_NOT_COVERED',
        severity: BacktestIssueSeverity.blocking,
        message: '요청 시작일이 가용 가격 범위보다 앞섭니다.',
      ),
    );
  }
  if (end != null && !end.isAfter(today)) {
    final expected = latestCompletedBacktestSession(now, through: end);
    final missing =
        policy.requireLatestSessionCoverage &&
        !normalized.any((bar) => bar.$1 == expected);
    if (missing) {
      issues.add(
        BacktestDataIssue(
          code: 'END_NOT_COVERED',
          severity: BacktestIssueSeverity.blocking,
          message: '요청 기간의 마지막 마감일 ${_dateList([expected])} 종가가 없습니다.',
        ),
      );
    } else if (end.isAfter(availableEnd)) {
      final blocking =
          !policy.requireLatestSessionCoverage &&
          calendarDayDifference(end, availableEnd) > 4;
      issues.add(
        BacktestDataIssue(
          code: blocking ? 'END_NOT_COVERED' : 'LATEST_END_PARTIAL',
          severity: blocking
              ? BacktestIssueSeverity.blocking
              : BacktestIssueSeverity.warning,
          message: blocking
              ? '요청 종료일까지 가격 데이터가 없습니다.'
              : '종료일 직전의 마감 종가 ${_dateList([availableEnd])}까지 계산합니다.',
        ),
      );
    }
  }
  if (requestedEnd == null && fetchedAtUtc != null) {
    final age = now.toUtc().difference(fetchedAtUtc.toUtc()).inHours;
    if (age >= 20) {
      issues.add(
        const BacktestDataIssue(
          code: 'LATEST_DATA_STALE',
          severity: BacktestIssueSeverity.warning,
          message: '최신 가격 데이터의 조회 시각이 오래되었습니다.',
        ),
      );
    }
  }
  if (fetchedAtUtc == null) {
    issues.add(
      const BacktestDataIssue(
        code: 'FETCH_TIME_UNKNOWN',
        severity: BacktestIssueSeverity.warning,
        message: '가격 데이터의 조회 시각을 알 수 없습니다.',
      ),
    );
  }

  if (policy.requireLatestSessionCoverage && requestedEnd == null) {
    final expected = latestCompletedBacktestSession(now);
    if (availableEnd.isBefore(expected)) {
      issues.add(
        BacktestDataIssue(
          code: 'LATEST_SESSION_NOT_COVERED',
          severity: BacktestIssueSeverity.blocking,
          message:
              '최신 가용 가격일이 완료된 최근 거래일보다 오래됐습니다 '
              '(필요 ${_dateList([expected])}, 실제 ${_dateList([availableEnd])}).',
        ),
      );
    }
  }

  final result = normalized
      .where(
        (p) => !p.$1.isBefore(start) && (end == null || !p.$1.isAfter(end)),
      )
      .toList(growable: false);
  if (result.length < 2) {
    issues.add(
      const BacktestDataIssue(
        code: 'TOO_FEW_RESULT_BARS',
        severity: BacktestIssueSeverity.blocking,
        message: '실제 계산 구간에는 최소 2개 가격 봉이 필요합니다.',
      ),
    );
  }
  final effectiveStart = result.isEmpty ? availableStart : result.first.$1;
  final effectiveEnd = result.isEmpty ? availableEnd : result.last.$1;

  if (result.isNotEmpty) {
    final (missing, unexpected) = _checkRange(
      result.map((point) => point.$1).toSet(),
      effectiveStart,
      effectiveEnd,
      includeEnd: true,
    );
    if (missing.isNotEmpty) {
      issues.add(
        BacktestDataIssue(
          code: 'MISSING_TRADING_DAYS',
          severity: BacktestIssueSeverity.blocking,
          message: '정상 거래일 가격이 누락되었습니다: ${missing.labels}',
        ),
      );
    }
    if (unexpected.isNotEmpty) {
      issues.add(
        BacktestDataIssue(
          code: 'UNEXPECTED_MARKET_CLOSED_BARS',
          severity: BacktestIssueSeverity.blocking,
          message: '휴장일로 확인되는 가격 봉이 포함되었습니다: ${unexpected.labels}',
        ),
      );
    }
  }
  if (policy.requireEngineInputContinuity &&
      result.isNotEmpty &&
      availableStart.isBefore(effectiveStart)) {
    final (missing, unexpected) = _checkRange(
      normalized.map((point) => point.$1).toSet(),
      availableStart,
      effectiveStart,
      includeEnd: false,
    );
    if (missing.isNotEmpty) {
      issues.add(
        BacktestDataIssue(
          code: 'MISSING_ENGINE_INPUT_DAYS',
          severity: BacktestIssueSeverity.blocking,
          message: '지표·워밍업 구간의 정상 거래일 가격이 누락됐습니다: ${missing.labels}',
        ),
      );
    }
    if (unexpected.isNotEmpty) {
      issues.add(
        BacktestDataIssue(
          code: 'UNEXPECTED_ENGINE_INPUT_BARS',
          severity: BacktestIssueSeverity.blocking,
          message: '지표·워밍업 구간에 휴장일 가격 봉이 포함됐습니다: ${unexpected.labels}',
        ),
      );
    }
  }
  final warmup = normalized.where((p) => p.$1.isBefore(effectiveStart)).length;
  if (warmup < requiredWarmupBars) {
    issues.add(
      BacktestDataIssue(
        code: 'INSUFFICIENT_WARMUP',
        severity: BacktestIssueSeverity.blocking,
        message: '워밍업 가격 봉이 부족합니다 (필요 $requiredWarmupBars, 실제 $warmup).',
      ),
    );
  }

  var largestGap = 0;
  for (var i = 1; i < result.length; i++) {
    final missingDays =
        calendarDayDifference(result[i].$1, result[i - 1].$1) - 1;
    if (missingDays > largestGap) largestGap = missingDays;
  }
  if (largestGap >= 7) {
    issues.add(
      BacktestDataIssue(
        code: 'INTERNAL_LONG_GAP',
        severity: BacktestIssueSeverity.warning,
        message: '실제 가격 봉 사이에 최대 $largestGap일 공백이 있습니다.',
      ),
    );
  }

  if (requireWeekModes && result.isNotEmpty) {
    final modes = weekModes ?? const <WeekMode>[];
    final uncovered = result.any(
      (p) => !modes.any((m) => !p.$1.isBefore(m.start) && !p.$1.isAfter(m.end)),
    );
    if (uncovered) {
      issues.add(
        const BacktestDataIssue(
          code: 'REGIME_MODE_UNCOVERED',
          severity: BacktestIssueSeverity.blocking,
          message: '동파 주간 모드가 없는 가격 봉이 있습니다.',
        ),
      );
    }
  }

  final baseline = normalized
      .lastWhere(
        (p) => p.$1.isBefore(effectiveStart),
        orElse: () => (
          effectiveStart,
          result.isEmpty ? normalized.first.$2 : result.first.$2,
        ),
      )
      .$1;
  final engineInputBars = normalized
      .where((p) => !p.$1.isAfter(effectiveEnd))
      .length;
  return BacktestDataCoverage(
    requestedStart: start,
    requestedEnd: end,
    availableStart: availableStart,
    availableEnd: availableEnd,
    effectiveStart: effectiveStart,
    effectiveEnd: effectiveEnd,
    baselineDate: baseline,
    engineInputBarCount: engineInputBars,
    warmupBarCount: warmup,
    resultBarCount: result.length,
    largestGapCalendarDays: largestGap,
    issues: issues,
  );
}

/// Last completed US session, including an early close when applicable.
DateTime latestCompletedBacktestSession(DateTime nowEt, {DateTime? through}) {
  final today = normalizeBacktestDate(nowEt);
  var cursor =
      nowEt.hour * 60 + nowEt.minute < NyseCalendarStore.closeMinute(today)
      ? shiftCivilDate(today, -1)
      : today;
  if (through != null && normalizeBacktestDate(through).isBefore(cursor)) {
    cursor = normalizeBacktestDate(through);
  }
  while (!UsEquityBacktestCalendar.isTradingDay(cursor)) {
    cursor = shiftCivilDate(cursor, -1);
  }
  return cursor;
}

(_FlaggedDays, _FlaggedDays) _checkRange(
  Set<DateTime> observed,
  DateTime from,
  DateTime to, {
  required bool includeEnd,
}) {
  final missing = _FlaggedDays();
  final unexpected = _FlaggedDays();
  for (final day in UsEquityBacktestCalendar.daysBetween(
    from,
    to,
    includeEnd: includeEnd,
  )) {
    final present = observed.contains(day.date);
    if (day.tradingDay && !present) missing.add(day.date);
    if (!day.tradingDay && present) unexpected.add(day.date);
  }
  return (missing, unexpected);
}

const _dateLimit = 5;

/// The UI only needs the earliest dates and the exact remaining count.
/// A sparse price history can otherwise allocate a list larger than the input.
class _FlaggedDays {
  final _examples = <DateTime>[];
  int _total = 0;

  void add(DateTime date) {
    if (_examples.length < _dateLimit) _examples.add(date);
    _total++;
  }

  bool get isNotEmpty => _total != 0;
  String get labels => _dateList(_examples, total: _total);
}

String _dateList(List<DateTime> values, {int? total}) {
  final count = total ?? values.length;
  final labels = values
      .take(_dateLimit)
      .map((date) {
        return '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}';
      })
      .join(', ');
  return count <= _dateLimit ? labels : '$labels 외 ${count - _dateLimit}일';
}
