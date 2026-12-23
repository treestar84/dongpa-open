// Deterministic, offline samples. No exchange prices or broker responses.
// Run from the repository root. Only --write replaces tracked test fixtures.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/data/backtest/us_equity_calendar.dart';

List<DateTime> _sessions(DateTime start, DateTime end) => [
  for (
    var date = start;
    !date.isAfter(end);
    date = date.add(const Duration(days: 1))
  )
    if (UsEquityBacktestCalendar.isTradingDay(date)) date,
];

int _triangle(int index, int halfPeriod) =>
    halfPeriod - (index % (2 * halfPeriod) - halfPeriod).abs();

double _price(String symbol, int i, DateTime date) {
  final cents = switch (symbol) {
    'SOXL' => 3400 + i * 2 + _triangle(i, 22) * 67 + _triangle(i, 4) * 42,
    'QQQ' => 38000 + i * 10 + _triangle(i, 48) * 111,
    'SGOV' => 10000 + date.day,
    _ => throw ArgumentError.value(symbol),
  };
  return cents / 100;
}

Map<String, Object> _sampleSnapshot() {
  final end = DateTime.utc(2026, 6, 1);
  final days = _sessions(DateTime.utc(2026, 2, 2), end);
  final benchmark = _sessions(DateTime.utc(2025, 6, 2), end);
  // A jump closes older lots. The next three sessions open separate lots.
  const tail = [100.0, 99.0, 100.0, 101.0];
  final start = days.length - tail.length;
  final prices = [
    for (var i = 0; i < days.length; i++)
      [
        dateDash(days[i]),
        i < start ? 70 + _triangle(i, 6) * 0.8 : tail[i - start],
      ],
  ];
  return {
    'prices': prices,
    'symbol_prices': {'SOXL': prices},
    'rsi_prices': [
      for (var i = 0; i < benchmark.length; i++)
        [dateDash(benchmark[i]), 400 + (i - 168).abs() * 0.5],
    ],
    'fetched_at': '2026-06-02T00:00:00Z',
    'source_version': 'synthetic-v1',
  };
}

Map<String, String> syntheticMarketFixtures() {
  final days = _sessions(DateTime.utc(2024, 6, 3), DateTime.utc(2026, 11, 11));
  final files = <String, String>{};
  for (final symbol in ['SOXL', 'QQQ', 'SGOV']) {
    final series = {
      'meta': {'symbol': symbol, 'currency': 'USD'},
      'timestamp': [
        for (final day in days)
          day.add(const Duration(hours: 15)).millisecondsSinceEpoch ~/ 1000,
      ],
      'events': {'splits': <String, Object>{}},
      'indicators': {
        'quote': [
          {
            'close': [
              for (var i = 0; i < days.length; i++) _price(symbol, i, days[i]),
            ],
          },
        ],
      },
    };
    files['$symbol.json'] = _json({
      'chart': {
        'result': [series],
        'error': null,
      },
    });
  }

  // The separate reference shape exercises the distribution cross-check.
  final distributions = [
    for (var month = 2; month <= 11; month++)
      days.where((d) => d.year == 2026 && d.month == month).take(4).toList(),
  ];
  files['distributions.json'] = _json([
    for (final group in distributions)
      {
        'symbol': 'SGOV',
        'exDate': dateDash(group.first),
        'payDate': dateDash(group.last),
        'amount': (22 + group.first.month) / 100,
      },
  ]);
  files['distribution-reference.json'] = _json({
    'exDate': {
      'value': [for (final group in distributions) dateCompact(group.first)],
    },
    'payableDate': {
      'value': [for (final group in distributions) dateCompact(group.last)],
    },
    'totalDistribution': {
      'value': [
        for (final group in distributions) (22 + group.first.month) / 100,
      ],
    },
  });
  files['manifest.json'] =
      '${const JsonEncoder.withIndent('  ').convert({
        'source': 'synthetic-v1',
        'sessions': days.length,
        'files': {for (final entry in files.entries) entry.key: sha256.convert(utf8.encode(entry.value)).toString()},
      })}\n';
  return {
    for (final entry in files.entries)
      'test/fixtures/portfolio_loop_2026/${entry.key}': entry.value,
    'test/fixtures/dongpa_live/synthetic_snapshot.json': _json(
      _sampleSnapshot(),
    ),
  };
}

String _json(Object value) => '${jsonEncode(value)}\n';

void main(List<String> arguments) {
  if (arguments.length > 1 ||
      (arguments.isNotEmpty &&
          !const ['--check', '--write'].contains(arguments.single))) {
    throw ArgumentError('Expected --check or --write');
  }
  for (final entry in syntheticMarketFixtures().entries) {
    final file = File(entry.key);
    if (arguments.contains('--write')) {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    } else if (!file.existsSync() || file.readAsStringSync() != entry.value) {
      throw StateError('Synthetic fixture mismatch: ${entry.key}');
    }
  }
}
