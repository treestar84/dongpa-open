import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/dongpa/dongpa_types.dart';
import 'backtest_data_preflight.dart';

String marketDataSha256({
  required String symbol,
  required List<(DateTime, double)> prices,
  required DateTime simulationEnd,
  List<WeekMode> weekModes = const [],
  List<String> signalInputs = const [],
}) {
  final sortedPrices =
      prices.map((p) => (normalizeBacktestDate(p.$1), p.$2)).toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
  DateTime? previous;
  for (final (date, close) in sortedPrices) {
    if (!close.isFinite || close <= 0) {
      throw ArgumentError.value(close, 'prices', '가격은 유한한 양수여야 합니다');
    }
    if (previous != null && !date.isAfter(previous)) {
      throw ArgumentError.value(date, 'prices', '가격 날짜는 중복 없이 오름차순이어야 합니다');
    }
    previous = date;
  }
  final sortedModes = weekModes.toList()
    ..sort((a, b) {
      final start = normalizeBacktestDate(
        a.start,
      ).compareTo(normalizeBacktestDate(b.start));
      if (start != 0) return start;
      final end = normalizeBacktestDate(
        a.end,
      ).compareTo(normalizeBacktestDate(b.end));
      return end != 0 ? end : a.mode.name.compareTo(b.mode.name);
    });
  final canonical = StringBuffer('backtest-market-input-v1\n');
  canonical.writeln(symbol.toUpperCase());
  canonical.writeln(_date(simulationEnd));
  for (final (date, close) in sortedPrices) {
    canonical.writeln('${_date(date)},${close.toStringAsFixed(8)}');
  }
  canonical.writeln('--week-modes--');
  for (final mode in sortedModes) {
    canonical.writeln(
      '${_date(mode.start)},${_date(mode.end)},${mode.mode.name}',
    );
  }
  canonical.writeln('--signal-inputs--');
  final sortedSignalInputs = signalInputs.toList()..sort();
  for (final value in sortedSignalInputs) {
    canonical.writeln(value);
  }
  return sha256.convert(utf8.encode(canonical.toString())).toString();
}

String _date(DateTime value) {
  final date = normalizeBacktestDate(value);
  return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}
