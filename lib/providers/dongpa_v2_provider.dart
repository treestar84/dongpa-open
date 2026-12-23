import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/trading_date.dart';
import '../data/dongpa_v2/dongpa_v2_engine.dart';
import '../data/dongpa_v2/dongpa_v2_calendar.dart';
import '../data/repositories/dongpa_v2_config_repository.dart';
import '../domain/broker/broker_types.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/dongpa_v2/dongpa_v2_config.dart';
import '../domain/dongpa_v2/dongpa_v2_types.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';

final dongpaV2ConfigRepositoryProvider = Provider((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return DongpaV2ConfigRepository(brokerScope: brokerScope);
});

final dongpaV2SettingsProvider = FutureProvider<DongpaV2Settings>((ref) async {
  return await ref.watch(dongpaV2ConfigRepositoryProvider).load() ??
      DongpaV2Settings.standardDefault;
});

/// V1 가격 캐시를 우선 재사용하되, V1 시작일이 V2보다 늦어 V2 첫 거래일의
/// 직전 종가가 없는 경우에는 V2 시작일 기준으로 확장 fetch한다. V1 계산식은
/// 건드리지 않고 동일 캐시에 과거 구간만 넓혀 저장한다.
final dongpaV2PriceDataProvider = FutureProvider<DongpaPriceData>((ref) async {
  final settings = await ref.watch(dongpaV2SettingsProvider.future);
  final base = await ref.watch(dongpaPriceDataProvider.future);
  if (_hasV2Coverage(base, settings.startDate)) return base;

  final fetched = await ref
      .watch(dongpaMarketDataFetcherProvider)
      .fetchPriceData(
        startDate: settings.startDate,
        existingSimCutoff: base.simCutoff,
      );
  if (!_hasV2Coverage(fetched, settings.startDate)) {
    throw StateError('V2 시작일 직전 SOXL 종가 또는 QQQ RSI 이력이 부족합니다');
  }
  await ref.watch(dongpaPriceStoreProvider).save(fetched);
  return fetched;
});

final dongpaV2StateProvider = FutureProvider.autoDispose<DongpaV2State>((
  ref,
) async {
  final settings = await ref.watch(dongpaV2SettingsProvider.future);
  final priceData = await ref.watch(dongpaV2PriceDataProvider.future);
  if (priceData.prices.isEmpty) {
    throw StateError('V2 SOXL 가격 데이터가 비어 있습니다');
  }
  final cutoff = priceData.simCutoff == null
      ? _requiredDate(priceData.prices.last.$1, 'SOXL 마지막 가격일')
      : _requiredDate(priceData.simCutoff!, '시뮬레이션 컷오프');
  final strategyPrices = _parsePriceBars(priceData.prices, 'SOXL');
  final rsiPrices = _parsePriceBars(priceData.rsiPrices, 'QQQ');
  final suppliedWeeklyRsi = _parseWeeklyRsi(priceData.weeklyRsiValues);
  return Isolate.run(
    () => const DongpaV2Engine().build(
      settings: settings,
      prices: strategyPrices,
      rsiPrices: rsiPrices,
      suppliedWeeklyRsi: suppliedWeeklyRsi,
      asOfDate: cutoff,
    ),
  );
});

DateTime? _parseDate(String? value) {
  if (value == null || value.length != 10) return null;
  final parts = value.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

DateTime _requiredDate(String value, String label) {
  final date = _parseDate(value);
  if (date == null) throw StateError('V2 $label 날짜 형식이 잘못되었습니다: $value');
  return date;
}

List<DongpaV2PriceBar> _parsePriceBars(
  List<(String, double)> values,
  String label,
) => [
  for (var index = 0; index < values.length; index++)
    DongpaV2PriceBar(
      date: _requiredDate(values[index].$1, '$label[$index]'),
      close: values[index].$2,
    ),
];

List<(DateTime, DateTime, double)> _parseWeeklyRsi(
  List<(String, String, double)> values,
) => [
  for (var index = 0; index < values.length; index++)
    (
      _requiredDate(values[index].$1, '주간 RSI[$index] 시작일'),
      _requiredDate(values[index].$2, '주간 RSI[$index] 종료일'),
      values[index].$3,
    ),
];

bool _hasV2Coverage(DongpaPriceData data, DateTime startDate) {
  final soxlDates = _validatedDailyDates(data.prices);
  if (soxlDates == null || soxlDates.isEmpty) return false;
  final endDate = data.simCutoff == null
      ? soxlDates.last
      : _parseDate(data.simCutoff);
  if (endDate == null) return false;
  final previousTradingDate = DongpaV2Calendar.previousTradingDay(startDate);
  if (!soxlDates.contains(previousTradingDate) ||
      !_hasContinuousTradingDays(soxlDates, previousTradingDate, endDate)) {
    return false;
  }

  final rsiCoverageStart = shiftCivilDate(startDate, -112);
  final allRawRsiDates = _validatedDailyDates(data.rsiPrices);
  final rawRsiDates = allRawRsiDates
      ?.where((date) => !date.isAfter(startDate))
      .toList(growable: false);
  final rawRsiWeeks = {
    for (final date in rawRsiDates ?? const <DateTime>[]) mondayOfWeek(date),
  };
  final hasRawRsiHistory =
      allRawRsiDates != null &&
      rawRsiWeeks.length >= 17 &&
      rawRsiDates!.any((date) => !date.isAfter(rsiCoverageStart)) &&
      _hasContinuousTradingDays(
        allRawRsiDates,
        shiftCivilDate(startDate, -140),
        endDate,
      );

  final weeklyRsiEnds = _validatedWeeklyRsiEnds(data.weeklyRsiValues);
  final usableWeeklyEnds = weeklyRsiEnds
      ?.where((date) => !date.isAfter(endDate))
      .toList(growable: false);
  final historicalWeeklyEnds = usableWeeklyEnds
      ?.where((date) => !date.isAfter(startDate))
      .toSet();
  final hasWeeklyRsiHistory =
      usableWeeklyEnds != null &&
      usableWeeklyEnds.isNotEmpty &&
      historicalWeeklyEnds!.length >= 2 &&
      historicalWeeklyEnds.any(
        (date) => !date.isAfter(shiftCivilDate(startDate, -7)),
      ) &&
      calendarDayDifference(endDate, usableWeeklyEnds.last) <= 4;
  // The engine deliberately gives supplied weekly RSI precedence whenever
  // that list is non-empty. Mirror that rule here: stale/corrupt weekly rows
  // must trigger a repair fetch instead of passing coverage because an unused
  // raw QQQ source happens to be complete.
  return data.weeklyRsiValues.isNotEmpty
      ? hasWeeklyRsiHistory
      : hasRawRsiHistory;
}

List<DateTime>? _validatedDailyDates(List<(String, double)> values) {
  final dates = <DateTime>[];
  DateTime? previous;
  for (final (rawDate, close) in values) {
    final date = _parseDate(rawDate);
    if (date == null ||
        !DongpaV2Calendar.isTradingDay(date) ||
        !close.isFinite ||
        close <= 0 ||
        (previous != null && !date.isAfter(previous))) {
      return null;
    }
    dates.add(date);
    previous = date;
  }
  return dates;
}

List<DateTime>? _validatedWeeklyRsiEnds(List<(String, String, double)> values) {
  final ends = <DateTime>[];
  DateTime? previousEnd;
  for (final (rawStart, rawEnd, rsi) in values) {
    final start = _parseDate(rawStart);
    final end = _parseDate(rawEnd);
    if (start == null ||
        end == null ||
        start.isAfter(end) ||
        !rsi.isFinite ||
        rsi < 0 ||
        rsi > 100 ||
        (previousEnd != null && !start.isAfter(previousEnd))) {
      return null;
    }
    ends.add(end);
    previousEnd = end;
  }
  return ends;
}

bool _hasContinuousTradingDays(
  List<DateTime> dates,
  DateTime rawStart,
  DateTime rawEnd,
) {
  final observed = dates.toSet();
  var cursor = DateTime(rawStart.year, rawStart.month, rawStart.day);
  final end = DateTime(rawEnd.year, rawEnd.month, rawEnd.day);
  while (!cursor.isAfter(end)) {
    if (DongpaV2Calendar.isTradingDay(cursor) && !observed.contains(cursor)) {
      return false;
    }
    cursor = shiftCivilDate(cursor, 1);
  }
  return true;
}
