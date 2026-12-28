import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/backtest_data_preflight.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import 'package:trade_bot/domain/backtest/backtest_data_contract.dart';

typedef _Calendar = UsEquityBacktestCalendar;

void main() {
  test('범위 끝, 시각 포함 UTC 입력, 빈 범위와 연도 경계의 판정이 단일 조회와 같다', () {
    for (final year in [0, 1999, 2012, 2018, 2021, 2022, 2025, 2026]) {
      final from = DateTime.utc(year, 1, 1, 23, 59);
      final to = DateTime.utc(year + 1, 1, 2, 1);
      final days = _Calendar.daysBetween(from, to).toList();
      var expected = DateTime(year);
      final closures = <DateTime>[];
      for (final day in days) {
        expect(day.date, expected);
        expect(day.date.isUtc, isFalse);
        final open = _Calendar.isTradingDay(expected);
        expect(day.tradingDay, open);
        if (!open && expected.weekday <= DateTime.friday) {
          closures.add(expected);
        }
        expected = shiftCivilDate(expected, 1);
      }
      expect(expected, DateTime(year + 1, 1, 3));
      expect(
        _Calendar.closedWeekdaysBetween(from, to),
        orderedEquals(closures),
      );
      expect(_Calendar.daysBetween(to, from), isEmpty);
      expect(_Calendar.daysBetween(from, from).single, days.first);
      expect(_Calendar.daysBetween(from, from, includeEnd: false), isEmpty);
      expect(
        _Calendar.daysBetween(from, to, includeEnd: false).last,
        days[days.length - 2],
      );
    }
  });

  test('다른 해의 순회와 반환 집합 변경은 진행 중인 판정에 영향을 주지 않는다', () {
    final start = DateTime(2024, 12, 31);
    final end = DateTime(2025, 1, 10);
    final seq = _Calendar.daysBetween(start, end);
    final first = seq.iterator;
    expect(first.moveNext(), isTrue);
    expect(first.current.date, start);
    final old = _Calendar.closedWeekdaysBetween(
      DateTime(2012, 10, 28),
      DateTime(2012, 10, 31),
    );
    expect(
      old,
      orderedEquals([DateTime(2012, 10, 29), DateTime(2012, 10, 30)]),
    );
    _Calendar.closedWeekdaysBetween(start, end).clear();
    final expected = [DateTime(2025, 1, 1), DateTime(2025, 1, 9)];
    expect(
      _Calendar.closedWeekdaysBetween(start, end),
      orderedEquals(expected),
    );
    final other = seq.toList();
    var position = 1;
    while (first.moveNext()) {
      expect(first.current, other[position++]);
    }
    expect(position, other.length);
    expect(
      _Calendar.closedWeekdaysBetween(DateTime(2022), DateTime(2022, 1, 2)),
      isEmpty,
    );
  });

  final first = DateTime(2024, 1, 2);
  final start = DateTime(2024, 5, 1);
  final end = DateTime(2024, 8, 30);
  BacktestDataCoverage check(
    List<DateTime> source, {
    DateTime? since,
    BacktestDataValidationPolicy policy = BacktestDataValidationPolicy.strict,
  }) => preflightBacktestData(
    prices: [for (final day in source) (day, 42.0)],
    requestedStart: since ?? start,
    requestedEnd: end,
    requiredWarmupBars: 1,
    now: DateTime(2024, 9, 4, 17),
    policy: policy,
  );
  const codes = [
    'MISSING_TRADING_DAYS',
    'UNEXPECTED_MARKET_CLOSED_BARS',
    'MISSING_ENGINE_INPUT_DAYS',
    'UNEXPECTED_ENGINE_INPUT_BARS',
  ];
  for (final count in [0, 1, 5, 6, 27]) {
    test('누락·휴장 각 $count건의 날짜 예시와 남은 수를 준비·결과 구간별로 보존한다', () {
      final observed = <DateTime>[];
      final flagged = [for (var i = 0; i < codes.length; i++) <DateTime>[]];
      for (var day = first; !day.isAfter(end); day = shiftCivilDate(day, 1)) {
        final open = _Calendar.isTradingDay(day);
        final bucket = flagged[(day.isBefore(start) ? 2 : 0) + (open ? 0 : 1)];
        final change =
            day != first && day != start && day != end && bucket.length < count;
        if (change) bucket.add(day);
        if (open != change) observed.add(day);
      }
      final report = check(observed);
      expect(report.effectiveStart, start);
      expect(report.effectiveEnd, end);
      final issues = report.issues
          .where((e) => codes.contains(e.code))
          .toList();
      expect(
        issues.map((e) => e.code),
        count == 0 ? isEmpty : orderedEquals(codes),
      );
      for (final (i, issue) in issues.indexed) {
        expect(issue.isBlocking, isTrue);
        final examples = flagged[i];
        expect(examples, hasLength(count));
        final dates = examples.take(5).map(dateDash).join(', ');
        final suffix = count > 5 ? ' 외 ${count - 5}일' : '';
        expect(issue.message, endsWith('$dates$suffix'));
      }
      final legacy = check(
        observed,
        policy: BacktestDataValidationPolicy.legacyCompatible,
      );
      expect(
        legacy.issues.where((e) => codes.skip(2).contains(e.code)),
        isEmpty,
      );
    });
  }

  test('휴장일로 시작해도 첫 결과일은 준비 구간에 포함되지 않는다', () {
    final closed = DateTime(2024, 5, 4);
    final report = check([
      DateTime(2024, 5, 3),
      closed,
      DateTime(2024, 5, 6),
    ], since: closed);
    final issues = report.issues.where((e) => codes.contains(e.code));
    expect(issues.single.code, 'UNEXPECTED_MARKET_CLOSED_BARS');
    expect(issues.single.message, endsWith('2024-05-04'));
  });

  test('역순의 직접 입력도 기존 INVALID_PRICE를 유지하고 역방향 순회는 생략한다', () {
    final report = check([end, start]);
    expect(report.issues.any((e) => e.code == 'INVALID_PRICE'), isTrue);
    expect(report.issues.where((e) => codes.contains(e.code)), isEmpty);
    expect(report.canExecute, isFalse);
  });
}
