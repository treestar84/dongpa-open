import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';
import '../tool/generate_market_fixtures.dart' show syntheticMarketFixtures;
import '../tool/portfolio_loop_data.dart';
import '../tool/portfolio_loop_replay.dart';
import '../tool/portfolio_loop_stress.dart';

List<LoopBar> fixture({bool flat = false}) {
  final result = <LoopBar>[];
  for (
    var d = DateTime(2025, 6, 2);
    !d.isAfter(DateTime(2026, 3, 31));
    d = shiftCivilDate(d, 1)
  ) {
    if (!UsEquityBacktestCalendar.isTradingDay(d)) continue;
    final n = result.length;
    result.add(
      LoopBar(
        d,
        flat ? 50 : cents(50 + math.sin(n / 4) * 8 + n * 0.02),
        500 + math.sin(n / 11) * 20,
        100,
      ),
    );
  }
  return result;
}

void main() {
  final start = DateTime(2026, 1, 2), end = DateTime(2026, 3, 31);

  test('every daily mark reconciles wealth and preserves funded cash', () {
    final report = replayPortfolio(
      fixture(),
      [],
      LoopScenario(start: start, end: end),
    );
    expect(report.rows.length, 61);
    for (final row in report.rows) {
      expect(row['conservationError'], lessThanOrEqualTo(0.031));
      expect(row['settledCash'], greaterThanOrEqualTo(0));
      expect(row['unsettled'], lessThanOrEqualTo((row['cash'] as num) + 0.031));
      final sleeves = (row['actualSleeves'] as Map).values.cast<double>();
      expect(
        sleeves.reduce((a, b) => a + b),
        closeTo(row['equity'] as double, .011),
      );
      if (row['dongpaBuyBlocked'] == true) expect(row['dongpaBuyQty'], 0);
      if (row['breakoutBuyBlocked'] == true) {
        expect(row['breakoutFillQty'], lessThanOrEqualTo(0));
      }
    }
    for (final e in report.events.where((e) => e['type'] == 'cash_transfer')) {
      expect(
        (e['dongpaUsd'] as num) +
            (e['breakoutUsd'] as num) +
            (e['reserveUsd'] as num),
        closeTo(0, 1e-9),
      );
    }
  });

  test(
    'future prices and completed-day horizon do not rewrite past cash or decisions',
    () {
      final bars = fixture();
      final cut = DateTime(2026, 2, 20);
      final short = replayPortfolio(
        bars.where((b) => !b.date.isAfter(cut)).toList(),
        [],
        LoopScenario(start: start, end: cut),
      );
      final long = replayPortfolio(
        bars,
        [],
        LoopScenario(start: start, end: end),
      );
      expect(long.rows.take(short.rows.length).toList(), short.rows);
      final mutated = bars
          .map(
            (b) => b.date.isAfter(cut)
                ? LoopBar(b.date, b.soxl * 3, b.qqq / 2, b.sgov / 2)
                : b,
          )
          .toList();
      final changed = replayPortfolio(
        mutated,
        [],
        LoopScenario(start: start, end: end),
      );
      expect(changed.rows.take(short.rows.length).toList(), short.rows);
      expect(
        long.events
            .where((e) => (e['date'] as String).compareTo('2026-02-20') <= 0)
            .toList(),
        short.events,
      );
    },
  );

  test('dividend is a receivable until pay date, never double-counted', () {
    final bars = fixture(flat: true);
    final report = replayPortfolio(
      bars,
      [LoopDistribution('SGOV', DateTime(2026, 1, 6), DateTime(2026, 1, 9), 1)],
      LoopScenario(
        start: start,
        end: DateTime(2026, 1, 12),
        commission: 0,
        fixedWeights: const {'bond_sgov': 1},
      ),
    );
    Map<String, dynamic> row(String d) =>
        report.rows.singleWhere((r) => r['date'] == d);
    final qty = row('2026-01-05')['bondQty'] as int;
    expect(qty, greaterThan(0));
    expect(row('2026-01-06')['receivable'], qty.toDouble());
    expect(row('2026-01-06')['equity'], 13000 + qty);
    expect(row('2026-01-08')['receivable'], qty.toDouble());
    expect(row('2026-01-09')['receivable'], 0);
    expect(row('2026-01-09')['equity'], 13000 + qty);
    expect(report.summary['grossIncomeUsd'], qty.toDouble());
  });

  test(
    'unapproved plan is not secretly applied and missed state blocks new buys',
    () {
      final dates = fixture()
          .where((b) => !b.date.isBefore(start) && !b.date.isAfter(end))
          .map((b) => b.date)
          .toSet();
      final report = replayPortfolio(
        fixture(),
        [],
        LoopScenario(
          start: start,
          end: end,
          approvalMissDates: {start},
          buyPauseDates: dates,
        ),
      );
      expect(
        report.rows.every(
          (r) =>
              r['dongpaQty'] == 0 && r['breakoutQty'] == 0 && r['bondQty'] == 0,
        ),
        isTrue,
      );
      expect(report.rows.first['targets'], {
        dongpaId: 0.0,
        breakoutId: 0.0,
        'bond_sgov': 13000.0,
      });
      expect(report.summary['finalEquity'], 13000);
    },
  );

  test(
    'zero-risk decision pauses entries without fabricating liquidation or funds',
    () {
      final report = replayPortfolio(
        fixture(),
        [],
        LoopScenario(
          start: start,
          end: end,
          dialChanges: {DateTime(2026, 2, 2): 0},
        ),
      );
      final after = report.rows.where(
        (r) => (r['date'] as String).compareTo('2026-02-02') >= 0,
      );
      expect(
        after.every(
          (r) => r['dongpaBuyQty'] == 0 && (r['breakoutFillQty'] as int) <= 0,
        ),
        isTrue,
      );
      expect(report.summary['maxConservationError'], lessThanOrEqualTo(.031));
    },
  );

  test(
    'missing, duplicate, invalid market facts and dividends stop the report',
    () {
      final bars = fixture();
      final c = LoopScenario(start: start, end: end);
      expect(
        () => replayPortfolio(
          bars.where((b) => b.date != DateTime(2026, 1, 12)).toList(),
          [],
          c,
        ),
        throwsArgumentError,
      );
      expect(
        () => replayPortfolio([...bars, bars.last], [], c),
        throwsArgumentError,
      );
      final bad = [...bars];
      bad[120] = LoopBar(bad[120].date, double.nan, 500, 100);
      expect(() => replayPortfolio(bad, [], c), throwsArgumentError);
      final d = LoopDistribution(
        'SGOV',
        DateTime(2026, 1, 6),
        DateTime(2026, 1, 9),
        1,
      );
      expect(() => replayPortfolio(bars, [d, d], c), throwsArgumentError);
      expect(
        () => replayPortfolio(
          bars,
          [],
          LoopScenario(
            start: start,
            end: end,
            fixedWeights: const {dongpaId: .8, breakoutId: .8},
          ),
        ),
        throwsArgumentError,
      );
    },
  );

  test('settlement skips exchange and bank-only holidays', () {
    expect(settlementDate(DateTime(2026, 11, 10), 0), DateTime(2026, 11, 12));
    expect(settlementDate(DateTime(2026, 10, 9), 0), DateTime(2026, 10, 13));
    expect(settlementDate(DateTime(2026, 7, 2), 0), DateTime(2026, 7, 6));
  });

  test('checked-in market samples exactly match the offline generator', () {
    for (final entry in syntheticMarketFixtures().entries) {
      expect(
        File(entry.key).readAsStringSync(),
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('a matching file hash cannot hide a duplicate reference payment', () {
    final dir = Directory.systemTemp.createTempSync('market-sample-');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final entry in syntheticMarketFixtures().entries) {
      if (!entry.key.contains('portfolio_loop_2026/')) continue;
      File(
        '${dir.path}/${entry.key.split('/').last}',
      ).writeAsStringSync(entry.value);
    }
    const name = 'distribution-reference.json';
    final file = File('${dir.path}/$name');
    final sample = jsonDecode(file.readAsStringSync()) as Map;
    for (final field in sample.values) {
      final values = field['value'] as List;
      values.last = values.first;
    }
    file.writeAsStringSync(jsonEncode(sample));
    expect(() => loadLoopData(dir.path), throwsStateError);
    final manifest = File('${dir.path}/manifest.json');
    final data = jsonDecode(manifest.readAsStringSync()) as Map;
    data['files'][name] = sha256.convert(file.readAsBytesSync()).toString();
    manifest.writeAsStringSync(jsonEncode(data));
    expect(() => loadLoopData(dir.path), throwsFormatException);
  });

  test('extended settlement reserves posted cents without an overdraft', () {
    final data = loadLoopData('test/fixtures/portfolio_loop_2026');
    final report = replayPortfolio(
      data.bars,
      data.distributions,
      LoopScenario(
        start: start,
        end: DateTime(2026, 11, 11),
        extraSettlementDays: 1,
      ),
    );
    expect(report.summary['maxConservationError'], lessThanOrEqualTo(.011));
    expect(report.rows.every((r) => (r['settledCash'] as num) >= 0), isTrue);
  });

  test(
    'hypothetical year end preserves all input bars and stops at 251 sessions',
    () {
      final data = loadLoopData('test/fixtures/portfolio_loop_2026');
      for (final name in ['up', 'whipsaw', 'crash']) {
        final extended = extendLoopStress(data.bars, name);
        expect(extended.take(data.bars.length), data.bars);
        expect(extended.last.date, DateTime(2026, 12, 31));
        expect(extended.where((b) => !b.date.isBefore(start)).length, 251);
      }
    },
  );

  test(
    'synthetic 2026 hashes, calendars, and final distribution are verified',
    () {
      final data = loadLoopData('test/fixtures/portfolio_loop_2026');
      expect(data.bars.last.date, DateTime(2026, 11, 11));
      expect(
        data.distributions
            .singleWhere((d) => d.symbol == 'SGOV' && d.exDate.month == 11)
            .amount,
        .33,
      );
      final report = replayPortfolio(
        data.bars,
        data.distributions,
        LoopScenario(start: start, end: DateTime(2026, 11, 11)),
      );
      expect(report.rows.length, 217);
      expect(report.summary['liveExecutionVerified'], isFalse);
      expect(report.summary['maxConservationError'], lessThanOrEqualTo(.031));
    },
  );
}
