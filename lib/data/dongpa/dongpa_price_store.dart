import '../../domain/dongpa/dongpa_types.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

class DongpaPriceStore {
  Future<DongpaPriceData?> load() async {
    final path = await AppPaths.dongpaDbFile();
    return JsonStore.readParsed(path, (json) {
      final data = _normalizeLegacyMetadata(DongpaPriceData.fromJson(json));
      _validate(data);
      return data;
    });
  }

  Future<void> save(DongpaPriceData data) async {
    _validate(data);
    await JsonStore.write(await AppPaths.dongpaDbFile(), data.toJson());
  }

  DongpaPriceData _normalizeLegacyMetadata(DongpaPriceData data) {
    final fetchedAt = data.fetchedAt;
    if (fetchedAt == null || DateTime.tryParse(fetchedAt) != null) return data;

    // 2026-07-17 이전 fetcher가 UTC ISO 문자열에 Z를 한 번 더
    // 붙여 `...ZZ`를 저장했다. 가격 본문이 정상인 기존 라이브
    // 캐시를 손상본으로 격리하지 않고 메타데이터만 정규화한다.
    if (fetchedAt.endsWith('ZZ')) {
      final normalized = fetchedAt.substring(0, fetchedAt.length - 1);
      if (DateTime.tryParse(normalized) != null) {
        return data.copyWith(fetchedAt: normalized);
      }
    }
    return data;
  }

  void _validate(DongpaPriceData data) {
    _validatePairs(data.prices, 'SOXL prices', requireNonEmpty: true);
    _validatePairs(data.rsiPrices, 'QQQ RSI prices', requireNonEmpty: true);
    if (data.fetchedAt != null && DateTime.tryParse(data.fetchedAt!) == null) {
      throw const FormatException('fetched_at 시각 형식이 잘못됐습니다');
    }
    if (data.simCutoff != null && !_isDate(data.simCutoff!)) {
      throw const FormatException('sim_cutoff 날짜 형식이 잘못됐습니다');
    }
    if (data.referenceToday != null && !_isDate(data.referenceToday!)) {
      throw const FormatException('reference_today 날짜 형식이 잘못됐습니다');
    }
    for (final entry in data.symbolPrices.entries) {
      if (entry.key.trim().isEmpty) {
        throw const FormatException('symbol_prices에 빈 종목 코드가 있습니다');
      }
      _validatePairs(
        entry.value,
        'symbol_prices.${entry.key}',
        requireNonEmpty: true,
      );
    }
    String? previousWeeklyEnd;
    for (final row in data.weeklyRsiValues) {
      if (!_isDate(row.$1) || !_isDate(row.$2)) {
        throw const FormatException('weekly_rsi_values 날짜 형식이 잘못됐습니다');
      }
      if (row.$1.compareTo(row.$2) > 0) {
        throw const FormatException('weekly_rsi_values 시작일이 종료일보다 늦습니다');
      }
      if (previousWeeklyEnd != null &&
          row.$2.compareTo(previousWeeklyEnd) <= 0) {
        throw const FormatException('weekly_rsi_values 종료일이 중복됐거나 오름차순이 아닙니다');
      }
      if (!row.$3.isFinite || row.$3 < 0 || row.$3 > 100) {
        throw const FormatException('weekly_rsi_values RSI 값이 범위를 벗어났습니다');
      }
      previousWeeklyEnd = row.$2;
    }
  }

  void _validatePairs(
    List<(String, double)> values,
    String label, {
    bool requireNonEmpty = false,
  }) {
    if (requireNonEmpty && values.isEmpty) {
      throw FormatException('$label 데이터가 비어 있습니다');
    }
    String? previousDate;
    for (final row in values) {
      if (!_isDate(row.$1)) {
        throw FormatException('$label 날짜 형식이 잘못됐습니다: ${row.$1}');
      }
      if (!row.$2.isFinite || row.$2 <= 0) {
        throw FormatException('$label 가격이 유효하지 않습니다: ${row.$2}');
      }
      if (previousDate != null && row.$1.compareTo(previousDate) <= 0) {
        throw FormatException('$label 날짜가 중복됐거나 오름차순이 아닙니다');
      }
      previousDate = row.$1;
    }
  }

  bool _isDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parts = value.split('-').map(int.parse).toList(growable: false);
    final date = DateTime.utc(parts[0], parts[1], parts[2]);
    return date.year == parts[0] &&
        date.month == parts[1] &&
        date.day == parts[2];
  }
}
