import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'portfolio_loop_replay.dart';

DateTime parseLoopDate(String s) {
  final d = DateTime.parse(s);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s) ||
      d.toIso8601String().substring(0, 10) != s) {
    throw FormatException('Invalid calendar date $s');
  }
  return DateTime(d.year, d.month, d.day);
}

({
  List<LoopBar> bars,
  List<LoopDistribution> distributions,
  Map<String, dynamic> manifest,
})
loadLoopData(String path) {
  final manifest =
      jsonDecode(File('$path/manifest.json').readAsStringSync())
          as Map<String, dynamic>;
  final fileHashes = manifest['files'] as Map<String, dynamic>;
  const requiredFiles = {
    'SOXL.json',
    'QQQ.json',
    'SGOV.json',
    'distributions.json',
    'distribution-reference.json',
  };
  if (fileHashes.length != requiredFiles.length ||
      !fileHashes.keys.toSet().containsAll(requiredFiles)) {
    throw FormatException('Incomplete/unexpected frozen-data manifest');
  }
  for (final entry in fileHashes.entries) {
    if (sha256
            .convert(File('$path/${entry.key}').readAsBytesSync())
            .toString() !=
        entry.value) {
      throw StateError('Data hash mismatch: ${entry.key}');
    }
  }
  final series = <String, Map<DateTime, double>>{};
  for (final symbol in ['SOXL', 'QQQ', 'SGOV']) {
    final root =
        jsonDecode(File('$path/$symbol.json').readAsStringSync()) as Map;
    final chart = root['chart'] as Map;
    if (chart['error'] != null || (chart['result'] as List).length != 1) {
      throw FormatException('Invalid chart $symbol');
    }
    final data = (chart['result'] as List).single as Map;
    if ((data['meta'] as Map)['symbol'] != symbol ||
        (data['meta'] as Map)['currency'] != 'USD') {
      throw FormatException('Symbol/currency mismatch $symbol');
    }
    if (((data['events'] as Map?)?['splits'] as Map?)?.isNotEmpty ?? false) {
      throw UnsupportedError(
        'Split requires explicit holdings/price adjustment: $symbol',
      );
    }
    final timestamps = data['timestamp'] as List;
    final closes =
        ((data['indicators'] as Map)['quote'] as List).single['close'] as List;
    if (timestamps.length != closes.length) {
      throw FormatException('Unaligned bars $symbol');
    }
    final prices = <DateTime, double>{};
    for (var i = 0; i < timestamps.length; i++) {
      final utc = DateTime.fromMillisecondsSinceEpoch(
        (timestamps[i] as int) * 1000,
        isUtc: true,
      );
      final date = DateTime(utc.year, utc.month, utc.day);
      final close = closes[i];
      if (close is! num ||
          !close.isFinite ||
          close <= 0 ||
          prices.containsKey(date)) {
        throw FormatException(
          'Bad/missing/duplicate daily close $symbol $date',
        );
      }
      prices[date] = cents(close.toDouble());
    }
    series[symbol] = prices;
  }
  final dates = series['SOXL']!.keys.toList();
  if (series.values.any(
    (s) => s.length != dates.length || dates.any((d) => !s.containsKey(d)),
  )) {
    throw FormatException(
      'Cross-asset calendar mismatch; intersection is forbidden',
    );
  }
  final rawDistributions =
      jsonDecode(File('$path/distributions.json').readAsStringSync()) as List;
  final distributions = [
    for (final d in rawDistributions)
      LoopDistribution(
        d['symbol'] as String,
        parseLoopDate(d['exDate'] as String),
        parseLoopDate(d['payDate'] as String),
        (d['amount'] as num).toDouble(),
      ),
  ];
  // Cross-check both representations, including the last distribution.
  // A truncated or duplicate schedule must not pass as a zero payment.
  final expected = distributions
      .where((d) => d.symbol == 'SGOV' && d.exDate.year == 2026)
      .toList();
  final months = expected.map((d) => d.exDate.month).toSet();
  if (expected.length != 10 ||
      months.length != 10 ||
      months.contains(1) ||
      months.contains(12)) {
    throw const FormatException('2026 SGOV distribution coverage incomplete');
  }
  final reference =
      jsonDecode(File('$path/distribution-reference.json').readAsStringSync())
          as Map;
  final exDates = reference['exDate']['value'] as List;
  final payDates = reference['payableDate']['value'] as List;
  final amounts = reference['totalDistribution']['value'] as List;
  if (exDates.length != expected.length ||
      exDates.length != payDates.length ||
      exDates.length != amounts.length) {
    throw const FormatException('Misaligned reference distribution data');
  }

  DateTime parseCompact(Object raw) {
    final s = raw.toString();
    if (!RegExp(r'^\d{8}$').hasMatch(s)) {
      throw const FormatException('Invalid distribution date');
    }
    return parseLoopDate(
      '${s.substring(0, 4)}-${s.substring(4, 6)}-${s.substring(6)}',
    );
  }

  final remaining = {for (final item in expected) item.exDate: item};
  for (var i = 0; i < exDates.length; i++) {
    final item = remaining.remove(parseCompact(exDates[i]));
    if (item == null ||
        item.payDate != parseCompact(payDates[i]) ||
        item.amount != double.parse(amounts[i].toString())) {
      throw const FormatException('SGOV distribution differs from reference');
    }
  }
  return (
    bars: [
      for (final d in dates)
        LoopBar(
          d,
          series['SOXL']![d]!,
          series['QQQ']![d]!,
          series['SGOV']![d]!,
        ),
    ],
    distributions: distributions,
    manifest: manifest,
  );
}
