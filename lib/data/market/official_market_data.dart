import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

enum OfficialMarketFeed {
  vix(
    'Cboe',
    'VIX 종가',
    'indexPoints',
    'S&P 500 옵션 가격에 반영된 향후 30일의 예상 변동성.',
    'https://cdn.cboe.com/api/global/us_indices/daily_prices/VIX_History.csv',
  ),
  sofr(
    '뉴욕 연은',
    'SOFR',
    'ratePercent',
    '미국 국채를 담보로 하루 동안 달러를 빌리는 금리. 다음 영업일에 발표됩니다.',
    'https://markets.newyorkfed.org/api/rates/secured/sofr/last/5.json',
  );

  const OfficialMarketFeed(
    this.publisher,
    this.label,
    this.measure,
    this.description,
    this.url,
  );
  final String publisher, label, measure, description, url;
}

class OfficialObservation {
  const OfficialObservation(this.day, this.value, this.fetchedAt, this.digest);
  final DateTime day, fetchedAt;
  final double value;
  final String digest;

  Map<String, dynamic> toJson(OfficialMarketFeed feed) => {
    'source': feed.url,
    'date': dateDash(day),
    'value': value,
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
    'sha256': digest,
  };

  static OfficialObservation fromJson(
    OfficialMarketFeed feed,
    Map<String, dynamic> data,
  ) {
    final value = (data['value'] as num).toDouble();
    final fetchedAt = DateTime.parse(data['fetchedAt'] as String);
    final digest = data['sha256'] as String;
    final day = _day(data['date'] as String);
    if (data['source'] != feed.url ||
        !fetchedAt.isUtc ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
        !_validValue(feed, value) ||
        day.isAfter(_etDate(fetchedAt))) {
      throw const FormatException('저장된 관측값을 확인할 수 없습니다.');
    }
    return OfficialObservation(day, value, fetchedAt, digest);
  }
}

DateTime _etDate(DateTime instant) {
  final et = toEt(instant);
  return DateTime.utc(et.year, et.month, et.day);
}

DateTime _day(String iso) {
  final d = DateTime.tryParse('${iso}T00:00:00Z');
  if (d == null || dateDash(d) != iso) throw const FormatException('기준일 오류');
  return d;
}

bool _validValue(OfficialMarketFeed feed, double value) =>
    value.isFinite && (feed != OfficialMarketFeed.vix || value > 0);

OfficialObservation parseOfficialObservation(
  OfficialMarketFeed feed,
  String body,
  DateTime fetchedAt,
) {
  final today = _etDate(fetchedAt);
  final seen = <DateTime>{};
  DateTime? latest;
  late double latestValue;
  void observe(DateTime day, double value) {
    if (day.isAfter(today) || !_validValue(feed, value) || !seen.add(day)) {
      throw const FormatException('기준일 또는 공표값이 올바르지 않습니다.');
    }
    if (latest == null || day.isAfter(latest!)) {
      latest = day;
      latestValue = value;
    }
  }

  switch (feed) {
    case OfficialMarketFeed.sofr:
      final rows = (jsonDecode(body) as Map)['refRates'] as List;
      for (final row in rows) {
        if (row['type'] != 'SOFR') throw const FormatException('금리 종류 불일치');
        final day = _day(row['effectiveDate'] as String);
        if (day == today) throw const FormatException('SOFR 발표 전 기준일');
        observe(day, (row['percentRate'] as num).toDouble());
      }
    case OfficialMarketFeed.vix:
      final lines = const LineSplitter().convert(body.trim());
      if (lines.isEmpty || lines.first.trim() != 'DATE,OPEN,HIGH,LOW,CLOSE') {
        throw const FormatException('VIX 종가 열을 찾을 수 없습니다.');
      }
      for (final line in lines.skip(1)) {
        final cells = line.split(',');
        final parts = cells.first.split('/');
        if (cells.length != 5 || parts.length != 3) {
          throw const FormatException('VIX 일별 자료 오류');
        }
        observe(
          _day('${parts[2]}-${parts[0]}-${parts[1]}'),
          double.parse(cells.last),
        );
      }
  }
  if (latest == null) throw const FormatException('공표값이 없습니다.');
  return OfficialObservation(
    latest!,
    latestValue,
    fetchedAt.toUtc(),
    sha256.convert(utf8.encode(body)).toString(),
  );
}

typedef OfficialFeedResult = ({
  OfficialObservation? observation,
  String? notice,
  bool cached,
});

class OfficialMarketRepository {
  OfficialMarketRepository({
    Dio? dio,
    Future<String> Function()? directory,
    DateTime Function()? clock,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 6),
               receiveTimeout: const Duration(seconds: 10),
             ),
           ),
       _directory = directory ?? AppPaths.appDataDir,
       _clock = clock ?? DateTime.now;
  final Dio _dio;
  final Future<String> Function() _directory;
  final DateTime Function() _clock;
  final _requests = <OfficialMarketFeed, Future<OfficialFeedResult>>{};

  Future<OfficialFeedResult> refresh(OfficialMarketFeed feed) =>
      _requests.putIfAbsent(
        feed,
        () => _refresh(feed).whenComplete(() {
          _requests.remove(feed);
        }),
      );

  Future<OfficialFeedResult> _refresh(OfficialMarketFeed feed) async {
    String? path;
    OfficialObservation? saved;
    try {
      path = '${await _directory()}/official_${feed.name}_v1.json';
      saved = await JsonStore.readParsed(
        path,
        (json) => OfficialObservation.fromJson(feed, json),
      );
      if (saved != null && saved.fetchedAt.isAfter(_clock().toUtc())) {
        saved = null;
      }
    } catch (_) {
      // Public data can still be fetched when the device cache is unavailable.
    }
    late final OfficialObservation fresh;
    try {
      final response = await _dio.get<String>(
        feed.url,
        options: Options(responseType: ResponseType.plain),
      );
      fresh = parseOfficialObservation(feed, response.data ?? '', _clock());
    } on DioException {
      return (
        observation: saved,
        cached: saved != null,
        notice: '출처에 연결할 수 없습니다.',
      );
    } catch (_) {
      return (
        observation: saved,
        cached: saved != null,
        notice: '공표 자료의 날짜나 형식을 확인할 수 없습니다.',
      );
    }
    if (saved != null && fresh.day.isBefore(saved.day)) {
      return (observation: saved, cached: true, notice: '출처가 이전 기준일을 반환했습니다.');
    }
    try {
      if (path == null) throw StateError('no cache');
      await JsonStore.write(path, fresh.toJson(feed));
    } catch (_) {
      return (
        observation: fresh,
        cached: false,
        notice: '이번 조회를 기기에 저장할 수 없습니다.',
      );
    }
    return (observation: fresh, cached: false, notice: null);
  }
}
