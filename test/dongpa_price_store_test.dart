import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/dongpa/dongpa_price_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';

import 'support/fake_path_provider.dart';

DongpaPriceData _data(double lastPrice) => DongpaPriceData(
  prices: [('2026-07-16', 40), ('2026-07-17', lastPrice)],
  rsiPrices: const [('2026-07-16', 500), ('2026-07-17', 505)],
  symbolPrices: {
    'SOXL': [('2026-07-16', 40), ('2026-07-17', lastPrice)],
  },
  fetchedAt: '2026-07-17T20:00:00Z',
  sourceVersion: 'live-yahoo-v1',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String path;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('dongpa_price_store_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
    path = p.join(tempDir.path, 'dongpa_db.json');
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('저장 후 로드는 가격과 메타데이터를 보존한다', () async {
    final store = DongpaPriceStore();
    await store.save(_data(41));

    final loaded = await store.load();

    expect(loaded?.prices.last, ('2026-07-17', 41));
    expect(loaded?.sourceVersion, 'live-yahoo-v1');
  });

  test('기존 fetcher가 만든 fetched_at ...ZZ 캐시는 격리하지 않고 복구한다', () async {
    final legacy = _data(41).toJson()..['fetched_at'] = '2026-07-17T20:00:00ZZ';
    await File(path).writeAsString(jsonEncode(legacy));

    final loaded = await DongpaPriceStore().load();

    expect(loaded?.prices.last, ('2026-07-17', 41));
    expect(loaded?.fetchedAt, '2026-07-17T20:00:00Z');
    expect(File(path).existsSync(), isTrue);
    expect(File('$path.corrupt').existsSync(), isFalse);
  });

  test('문법상 손상된 캐시는 격리하고 null을 반환한다', () async {
    await File(path).writeAsString('{broken');

    final loaded = await DongpaPriceStore().load();

    expect(loaded, isNull);
    expect(File(path).existsSync(), isFalse);
    expect(File('$path.corrupt').existsSync(), isTrue);
  });

  test('JSON은 정상이지만 가격 값이 손상된 캐시도 격리한다', () async {
    await File(path).writeAsString(
      jsonEncode({
        'prices': [
          ['2026-07-17', -1],
        ],
        'rsi_prices': [
          ['2026-07-17', 500],
        ],
      }),
    );

    final loaded = await DongpaPriceStore().load();

    expect(loaded, isNull);
    expect(File('$path.corrupt').existsSync(), isTrue);
  });

  test('메타데이터와 주간 RSI 순서가 손상된 캐시도 격리한다', () async {
    await File(path).writeAsString(
      jsonEncode({
        'prices': [
          ['2026-07-17', 41],
        ],
        'rsi_prices': [
          ['2026-07-17', 500],
        ],
        'fetched_at': 'not-a-time',
        'sim_cutoff': '2026-02-30',
        'weekly_rsi_values': [
          ['2026-07-13', '2026-07-17', 50],
          ['2026-07-06', '2026-07-10', 49],
        ],
      }),
    );

    final loaded = await DongpaPriceStore().load();

    expect(loaded, isNull);
    expect(File('$path.corrupt').existsSync(), isTrue);
  });

  test('빈 종목 시리즈는 저장하지 않는다', () async {
    final invalid = DongpaPriceData(
      prices: _data(41).prices,
      rsiPrices: _data(41).rsiPrices,
      symbolPrices: const {'SOXL': []},
      fetchedAt: '2026-07-17T20:00:00Z',
    );

    await expectLater(
      DongpaPriceStore().save(invalid),
      throwsA(isA<FormatException>()),
    );
    expect(File(path).existsSync(), isFalse);
  });

  test('동시 저장은 충돌 없이 마지막 호출의 완전한 캐시를 남긴다', () async {
    final store = DongpaPriceStore();

    await Future.wait([
      for (var i = 0; i < 20; i++) store.save(_data(41 + i.toDouble())),
    ]);

    final loaded = await store.load();
    expect(loaded?.prices.last.$2, 60);
    expect(
      tempDir.listSync().where(
        (entry) => entry.path.contains('dongpa_db.json.tmp.'),
      ),
      isEmpty,
    );
  });
}
