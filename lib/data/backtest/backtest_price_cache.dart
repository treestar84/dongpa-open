import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 백테스트 랩(모듈 D)이 임의 심볼 가격을 재요청 없이 재사용하기 위한
/// 심볼별 파일 캐시.
///
/// `lib/data/dongpa/dongpa_price_store.dart`의 영속 패턴(문서 디렉토리 +
/// tmp 파일 원자적 rename)을 그대로 따르되, 테스트에서 임시 디렉토리를
/// 주입할 수 있도록 디렉토리 해석 함수를 생성자에서 받는다.
class BacktestPriceCache {
  BacktestPriceCache({Future<Directory> Function()? directoryResolver})
    : _directoryResolver =
          directoryResolver ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _directoryResolver;

  /// 캐시 파일 상한. 초과분은 [save] 시 수정시각이 오래된 것부터 삭제한다.
  static const _maxCacheFiles = 20;
  static int _tempSequence = 0;

  /// 파일명에 넣기 전 심볼을 살균한다 — `[A-Z0-9.\-^]`만 허용, 그 외 문자는
  /// 제거해 경로 조작(`../evil` 등)이 파일 시스템 경로로 새어나가지 않게
  /// 한다. 살균 후 빈 문자열이면 심볼 자체가 유효하지 않다는 뜻이므로
  /// [ArgumentError]를 던진다.
  String _sanitize(String symbol) {
    final cleaned = symbol.replaceAll(RegExp(r'[^A-Z0-9.\-^]'), '');
    if (cleaned.isEmpty) {
      throw ArgumentError.value(symbol, 'symbol', '유효한 심볼이 아닙니다');
    }
    return cleaned;
  }

  String _filename(String symbol) =>
      'backtest_prices_${_sanitize(symbol)}.json';

  /// 캐시된 가격 목록과 조회 시각을 반환한다. 캐시가 없거나 손상되었으면 null.
  /// 신선도(만료) 판단은 호출자 몫이다 — fetchedAt을 그대로 노출한다.
  Future<({DateTime fetchedAt, List<(String, double)> prices})?> load(
    String symbol,
  ) async {
    try {
      final file = await _file(symbol);
      if (!file.existsSync()) return null;
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      // Pre-v2 entries did not establish currency, market or bar frequency.
      if (json['version'] != 2 || json['symbol'] != symbol) return null;
      final fetchedAt = DateTime.parse(json['fetched_at'] as String);
      final rawPrices = json['prices'] as List;
      final prices = rawPrices
          .map((e) => ((e as List)[0] as String, (e[1] as num).toDouble()))
          .toList();
      return (fetchedAt: fetchedAt, prices: prices);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(
    String symbol,
    List<(String, double)> prices, {
    DateTime? fetchedAtUtc,
  }) async {
    final file = await _file(symbol);
    final json = {
      'version': 2,
      'symbol': symbol,
      'fetched_at': (fetchedAtUtc ?? DateTime.now().toUtc()).toIso8601String(),
      'prices': prices.map((p) => [p.$1, p.$2]).toList(),
    };
    final sequence = _tempSequence++;
    final tmp = File(
      '${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.$sequence',
    );
    try {
      await tmp.writeAsString(jsonEncode(json), flush: true);
      await tmp.rename(file.path);
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {
        // 이미 rename됐거나 정리가 실패한 임시 파일은 다음 저장에
        // 영향을 주지 않는 고유 이름을 사용한다.
      }
    }
    await _evictOldest();
  }

  /// 캐시 파일이 [_maxCacheFiles]를 초과하면 수정시각이 오래된 것부터
  /// 삭제해 무한 누적을 막는다(임의 심볼을 계속 조회하는 백테스트 랩
  /// 특성상 디스크가 무한정 커질 수 있음).
  Future<void> _evictOldest() async {
    final dir = await _directoryResolver();
    if (!dir.existsSync()) return;
    final files = dir
        .listSync()
        .whereType<File>()
        .where(
          (f) =>
              f.path.contains('backtest_prices_') && f.path.endsWith('.json'),
        )
        .toList();
    if (files.length <= _maxCacheFiles) return;
    files.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
    final excess = files.length - _maxCacheFiles;
    for (var i = 0; i < excess; i++) {
      try {
        files[i].deleteSync();
      } catch (_) {
        // 삭제 실패는 무시 — 다음 save에서 다시 시도된다.
      }
    }
  }

  Future<File> _file(String symbol) async {
    final dir = await _directoryResolver();
    return File('${dir.path}/${_filename(symbol)}');
  }
}
