// 모듈 C 검증: BacktestPriceService의 Yahoo v8 응답 파싱과
// BacktestPriceCache의 파일 라운드트립을 확인한다.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:trade_bot/data/backtest/backtest_price_cache.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';

String _chartJson({
  required List<int> timestamps,
  required List<double?> closes,
}) {
  return jsonEncode({
    'chart': {
      'result': [
        {
          'timestamp': timestamps,
          'indicators': {
            'quote': [
              {'close': closes},
            ],
          },
        },
      ],
      'error': null,
    },
  });
}

void main() {
  group('BacktestPriceService', () {
    test('정상 응답을 날짜 오름차순 (dateStr, close) 목록으로 파싱한다', () async {
      final ts1 = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch ~/ 1000;
      final ts2 = DateTime.utc(2026, 1, 3).millisecondsSinceEpoch ~/ 1000;
      final client = MockClient((request) async {
        expect(request.url.path, '/v8/finance/chart/AAPL');
        return http.Response(
          _chartJson(timestamps: [ts1, ts2], closes: [100.123, 101.456]),
          200,
        );
      });

      final service = BacktestPriceService(client: client);
      final prices = await service.fetchDailyCloses(
        symbol: 'AAPL',
        start: DateTime.utc(2026, 1, 1),
        end: DateTime.utc(2026, 1, 5),
      );

      expect(prices, [('2026-01-02', 100.12), ('2026-01-03', 101.46)]);
    });

    test('null 종가 봉은 스킵한다', () async {
      final ts1 = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch ~/ 1000;
      final ts2 = DateTime.utc(2026, 1, 3).millisecondsSinceEpoch ~/ 1000;
      final ts3 = DateTime.utc(2026, 1, 4).millisecondsSinceEpoch ~/ 1000;
      final client = MockClient((request) async {
        return http.Response(
          _chartJson(timestamps: [ts1, ts2, ts3], closes: [10.0, null, 12.0]),
          200,
        );
      });

      final service = BacktestPriceService(client: client);
      final prices = await service.fetchDailyCloses(
        symbol: 'AAPL',
        start: DateTime.utc(2026, 1, 1),
        end: DateTime.utc(2026, 1, 5),
      );

      expect(prices, [('2026-01-02', 10.0), ('2026-01-04', 12.0)]);
    });

    test('존재하지 않는 심볼(404)은 예외를 던진다', () async {
      final client = MockClient((request) async {
        return http.Response('not found', 404);
      });

      final service = BacktestPriceService(client: client);
      expect(
        () => service.fetchDailyCloses(
          symbol: 'NOSUCH',
          start: DateTime.utc(2026, 1, 1),
          end: DateTime.utc(2026, 1, 5),
        ),
        throwsException,
      );
    });

    test('빈 result 배열은 예외를 던진다', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'chart': {'result': [], 'error': null},
          }),
          200,
        );
      });

      final service = BacktestPriceService(client: client);
      expect(
        () => service.fetchDailyCloses(
          symbol: 'EMPTY',
          start: DateTime.utc(2026, 1, 1),
          end: DateTime.utc(2026, 1, 5),
        ),
        throwsException,
      );
    });

    test('429(rate limit)는 한국어 안내 예외를 던진다', () async {
      final client = MockClient((request) async {
        return http.Response('too many requests', 429);
      });

      final service = BacktestPriceService(client: client);
      expect(
        () => service.fetchDailyCloses(
          symbol: 'AAPL',
          start: DateTime.utc(2026, 1, 1),
          end: DateTime.utc(2026, 1, 5),
        ),
        throwsA(
          predicate(
            (e) => e is Exception && e.toString().contains('요청이 너무 잦습니다'),
          ),
        ),
      );
    });

    test('timestamp 필드가 없는 결손 구조 응답은 TypeError 없이 예외를 던진다', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'indicators': {
                    'quote': [
                      {
                        'close': [1.0, 2.0],
                      },
                    ],
                  },
                },
              ],
              'error': null,
            },
          }),
          200,
        );
      });

      final service = BacktestPriceService(client: client);
      expect(
        () => service.fetchDailyCloses(
          symbol: 'BROKEN',
          start: DateTime.utc(2026, 1, 1),
          end: DateTime.utc(2026, 1, 5),
        ),
        throwsException,
      );
    });

    test('quote 배열이 빈 결손 구조 응답은 TypeError 없이 예외를 던진다', () async {
      final ts1 = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch ~/ 1000;
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'chart': {
              'result': [
                {
                  'timestamp': [ts1],
                  'indicators': {'quote': []},
                },
              ],
              'error': null,
            },
          }),
          200,
        );
      });

      final service = BacktestPriceService(client: client);
      expect(
        () => service.fetchDailyCloses(
          symbol: 'BROKEN2',
          start: DateTime.utc(2026, 1, 1),
          end: DateTime.utc(2026, 1, 5),
        ),
        throwsException,
      );
    });

    test('null 구조(chart 자체 없음) 응답은 TypeError 없이 예외를 던진다', () async {
      final client = MockClient((request) async {
        return http.Response(jsonEncode({'unexpected': true}), 200);
      });

      final service = BacktestPriceService(client: client);
      expect(
        () => service.fetchDailyCloses(
          symbol: 'BROKEN3',
          start: DateTime.utc(2026, 1, 1),
          end: DateTime.utc(2026, 1, 5),
        ),
        throwsException,
      );
    });

    test('timestamp와 close 개수가 다르면 일부 데이터만 사용하지 않는다', () async {
      final ts1 = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch ~/ 1000;
      final ts2 = DateTime.utc(2026, 1, 3).millisecondsSinceEpoch ~/ 1000;
      final client = MockClient((request) async {
        return http.Response(
          _chartJson(timestamps: [ts1, ts2], closes: [100.0]),
          200,
        );
      });

      final service = BacktestPriceService(client: client);
      expect(
        () => service.fetchDailyCloses(
          symbol: 'BROKEN4',
          start: DateTime.utc(2026, 1, 1),
          end: DateTime.utc(2026, 1, 5),
        ),
        throwsA(
          predicate(
            (error) =>
                error is Exception && error.toString().contains('개수가 다릅니다'),
          ),
        ),
      );
    });

    test('같은 날짜가 중복되면 응답의 마지막 종가를 사용한다', () async {
      final ts = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch ~/ 1000;
      final client = MockClient((request) async {
        return http.Response(
          _chartJson(timestamps: [ts, ts], closes: [100.0, 101.25]),
          200,
        );
      });

      final service = BacktestPriceService(client: client);
      final prices = await service.fetchDailyCloses(
        symbol: 'DUP',
        start: DateTime.utc(2026, 1, 1),
        end: DateTime.utc(2026, 1, 5),
      );

      expect(prices, [('2026-01-02', 101.25)]);
    });
  });

  group('BacktestPriceCache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'backtest_price_cache_test',
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('저장한 가격 목록을 그대로 다시 읽어온다', () async {
      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      final prices = [('2026-01-02', 10.0), ('2026-01-03', 11.5)];

      await cache.save('AAPL', prices);
      final loaded = await cache.load('AAPL');

      expect(loaded, isNotNull);
      expect(loaded!.prices, prices);
      expect(
        loaded.fetchedAt.isBefore(
          DateTime.now().toUtc().add(const Duration(seconds: 1)),
        ),
        isTrue,
      );
    });

    test('캐시가 없으면 null을 반환한다', () async {
      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      final loaded = await cache.load('MISSING');
      expect(loaded, isNull);
    });

    test('심볼마다 별도 파일로 저장된다', () async {
      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      await cache.save('AAPL', [('2026-01-02', 10.0)]);
      await cache.save('MSFT', [('2026-01-02', 20.0)]);

      expect(
        File('${tempDir.path}/backtest_prices_AAPL.json').existsSync(),
        isTrue,
      );
      expect(
        File('${tempDir.path}/backtest_prices_MSFT.json').existsSync(),
        isTrue,
      );
    });

    test('같은 심볼을 동시 저장해도 완전한 JSON 하나만 남는다', () async {
      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      final first = [('2026-01-02', 10.0)];
      final second = [('2026-01-02', 20.0)];

      await Future.wait([
        cache.save('AAPL', first),
        cache.save('AAPL', second),
      ]);

      final loaded = await cache.load('AAPL');
      expect(loaded, isNotNull);
      expect(loaded!.prices, hasLength(1));
      expect(loaded.prices.single.$1, '2026-01-02');
      expect(loaded.prices.single.$2, isIn([10.0, 20.0]));
      expect(
        tempDir.listSync().whereType<File>().where(
          (file) => file.path.contains('.tmp.'),
        ),
        isEmpty,
      );
    });

    test('경로 조작 문자가 섞인 심볼은 살균 후 안전한 파일명으로 저장된다', () async {
      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      await cache.save('../EVIL', [('2026-01-02', 10.0)]);

      // 허용 문자는 [A-Z0-9.\-^]뿐이므로 '/'는 제거되고 '../EVIL' → '..EVIL'.
      final expectedFile = File('${tempDir.path}/backtest_prices_..EVIL.json');
      expect(expectedFile.existsSync(), isTrue);
      // 상위 디렉터리로 탈출하는 파일이 생성되지 않았는지 확인.
      expect(
        Directory(tempDir.parent.path).listSync().whereType<File>().any(
          (f) => f.path.contains('EVIL') && !f.path.startsWith(tempDir.path),
        ),
        isFalse,
      );

      final loaded = await cache.load('../EVIL');
      expect(loaded, isNotNull);
      expect(loaded!.prices, [('2026-01-02', 10.0)]);
    });

    test('살균 후 빈 문자열이 되는 심볼은 ArgumentError를 던진다', () async {
      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      expect(
        () => cache.save('///', [('2026-01-02', 10.0)]),
        throwsArgumentError,
      );
    });

    test('캐시 파일이 상한(20개)을 초과하면 오래된 것부터 삭제된다', () async {
      final cache = BacktestPriceCache(directoryResolver: () async => tempDir);
      final baseline = DateTime.now();

      for (var i = 0; i < 20; i++) {
        final symbol = 'SYM$i';
        await cache.save(symbol, [('2026-01-02', 10.0)]);
        // 수정시각을 과거로 순차 이동해 SYM0이 가장 오래된 파일이 되도록
        // 강제한다(파일시스템 타임스탬프 해상도 이슈 회피 + 이후 생성될
        // SYM20의 실제 "현재시각" mtime보다 항상 과거이도록 보장).
        final file = File('${tempDir.path}/backtest_prices_$symbol.json');
        await file.setLastModified(
          baseline.subtract(Duration(seconds: 20 - i)),
        );
      }
      expect(tempDir.listSync().whereType<File>().length, 20);

      // 21번째 저장(실제 "현재시각" mtime, 위 20개보다 항상 최신) → 가장
      // 오래된(SYM0) 파일이 삭제되고 총 20개 유지.
      await cache.save('SYM20', [('2026-01-02', 10.0)]);

      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.length, 20);
      expect(
        File('${tempDir.path}/backtest_prices_SYM0.json').existsSync(),
        isFalse,
      );
      expect(
        File('${tempDir.path}/backtest_prices_SYM20.json').existsSync(),
        isTrue,
      );
    });
  });
}
