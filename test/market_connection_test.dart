import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/data/kis/kis_market_repository.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_repository.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

class _Prices extends KiwoomRepository {
  _Prices(this.price, {this.mismatch = false, this.waitFor});
  final Future<void>? waitFor;
  final double price;
  final bool mismatch;
  int calls = 0;
  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async {
    calls++;
    if (waitFor != null) await waitFor;
    return CurrentPrice(
      symbol: mismatch ? 'OTHER' : symbol,
      price: price,
      previousClose: 100,
      changeRate: price - 100,
    );
  }
}

class _Quotes implements KisMarketClient {
  _Quotes(this.raw);
  final Map<String, dynamic> raw;
  int calls = 0;
  @override
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  }) async {
    calls++;
    if (raw.isEmpty) throw const KisApiError('rate', code: 'EGW00201');
    return {'output': raw};
  }
}

void main() {
  const private = 'UNTRUSTED_INTERNAL_MESSAGE';
  Future<void> flush(ProviderContainer c) async {
    // Each source may trigger the next provider in the chain.
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration.zero);
      await c.pump();
    }
  }

  test('연결 검사 중 호출한 목록 future는 확정된 실제 시세를 기다린다', () async {
    final source = _Prices(109);
    final c = ProviderContainer(
      overrides: [
        kisClientProvider.overrideWith((_) async => null),
        kiwoomRepositoryProvider.overrideWith((_) async => source),
      ],
    );
    addTearDown(c.dispose);
    final first = await c.read(marketWatchSnapshotProvider.future);
    expect(first, hasLength(24));
    expect(first.first.quote.price, 109);
    expect(source.calls, 24);
  });
  for (final first in [true, false]) {
    test('미설정 확정 전에는 데모 없이 대기하고 두 조회처의 결과를 확인한다 · KIS 대기 $first', () async {
      final kis = Completer<KisClient?>();
      final other = Completer<KiwoomRepository?>();
      var calls = 0;
      final c = ProviderContainer(
        overrides: [
          kisClientProvider.overrideWith((_) => kis.future),
          kiwoomRepositoryProvider.overrideWith((_) {
            calls++;
            return other.future;
          }),
        ],
      );
      addTearDown(c.dispose);
      if (!first) kis.complete(null);
      final recorded = <MarketDataMode>[];
      c.listen(
        marketDataModeProvider,
        (_, m) => recorded.add(m),
        fireImmediately: true,
      );
      c.listen(selectedMarketQuoteProvider, (_, _) {}, fireImmediately: true);
      await flush(c);
      expect(c.read(marketDataModeProvider).isDemo, isFalse);
      expect(c.read(marketDataModeProvider).label, contains('확인 중'));
      expect(
        c.read(marketRealtimeClientProvider),
        isNot(isA<FixtureMarketRealtimeClient>()),
      );
      expect(c.read(selectedMarketQuoteProvider).valueOrNull, isNull);
      if (first) {
        expect(calls, 0);
        kis.complete(null);
        await flush(c);
      }
      expect(calls, 1);
      expect(recorded.every((m) => !m.isDemo), isTrue);
      other.complete(null);
      await flush(c);
      expect(c.read(marketDataModeProvider).isDemo, isTrue);
      final rows = await c.read(marketWatchSnapshotProvider.future);
      expect(rows, hasLength(24));
      expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 44.2);
      expect(c.read(marketRealtimeIsDemoProvider), isTrue);
    });
    test('설정 확인이 실패하면 데모로 전환하지 않는다 · KIS 실패 $first', () async {
      final backup = _Prices(109);
      final c = ProviderContainer(
        overrides: [
          kisClientProvider.overrideWith((_) async {
            if (first) throw StateError(private);
            return null;
          }),
          kiwoomRepositoryProvider.overrideWith((_) async {
            if (!first) throw StateError(private);
            return backup;
          }),
        ],
      );
      addTearDown(c.dispose);
      c.listen(selectedMarketQuoteProvider, (_, _) {}, fireImmediately: true);
      await flush(c);
      final state = c.read(selectedMarketQuoteProvider);
      expect(state.hasError, isTrue);
      expect(state.valueOrNull, isNull);
      expect(state.error.toString(), isNot(contains(private)));
      expect(c.read(marketDataModeProvider).isDemo, isFalse);
      expect(c.read(marketRealtimeIsDemoProvider), isFalse);
      expect(backup.calls, 0);
    });
  }

  test('키움 가격과 미제공 거래량을 구별하고 같은 조회처 재연결 중에는 이전 값을 지운다', () async {
    final source = _Prices(109);
    final next = Completer<KiwoomRepository?>();
    var times = 0;
    final c = ProviderContainer(
      overrides: [
        kisClientProvider.overrideWith((_) async => null),
        kiwoomRepositoryProvider.overrideWith(
          (_) async => times++ == 0 ? source : next.future,
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(selectedMarketQuoteProvider, (_, _) {}, fireImmediately: true);
    await flush(c);
    expect(c.read(marketDataModeProvider).label, contains('키움'));
    expect(c.read(marketRealtimeIsDemoProvider), isFalse);
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 109);
    expect(
      c.read(selectedMarketQuoteProvider).requireValue?.confirmedVolume,
      isNull,
    );
    expect(source.calls, 24);
    c.invalidate(kiwoomRepositoryProvider);
    await flush(c);
    expect(c.read(selectedMarketQuoteProvider).valueOrNull, isNull);
    expect(c.read(marketDataModeProvider).isDemo, isFalse);
    next.complete(_Prices(93));
    await flush(c);
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 93);
  });
  test('키움 응답의 종목이 요청과 다르면 보류한다', () async {
    final c = ProviderContainer(
      overrides: [
        kisClientProvider.overrideWith((_) async => null),
        kiwoomRepositoryProvider.overrideWith(
          (_) async => _Prices(100, mismatch: true),
        ),
      ],
    );
    addTearDown(c.dispose);
    await c.read(kisClientProvider.future);
    await c.read(kiwoomRepositoryProvider.future);
    await c.read(marketWatchSnapshotProvider.future);
    expect(
      c.read(selectedMarketQuoteProvider).requireValue?.direction,
      MarketPriceDirection.unavailable,
    );
  });

  for (final (raw, expected) in <(String, int?)>[
    ('0', 0),
    ('  0 ', 0),
    ('1,234', 1234),
    ('1234', 1234),
    ('', null),
    ('1,2', null),
    ('-1', null),
    ('0xff', null),
    ('1.1', null),
    ('NaN', null),
    ('9223372036854775808', null),
  ]) {
    test('KIS 거래량 "$raw"와 유효한 가격은 독립적으로 판정한다', () {
      final q = MarketQuote.fromKisPriceStrings(
        symbol: nas,
        price: '104',
        previousClose: '100',
        changeRate: '4',
        volume: raw,
        fetchedAt: stamp,
      );
      expect(q.confirmedVolume, expected);
      expect(q.direction, MarketPriceDirection.up);
      expect(q.price, 104);
    });
  }
  for (final (reply, ok) in [
    ('DNASEX', true),
    (' DAMSEX ', false),
    ('DNASOTHER', false),
    (' dnasex ', true),
  ]) {
    test('KIS가 명시한 종목과 거래소를 확인한다 · $reply', () async {
      final client = _Quotes({
        'rsym': reply,
        'last': '104',
        'base': '100',
        'rate': '4',
        'tvol': '0',
      });
      final repo = KisMarketRepository(client: client);
      final row = (await repo.getWatchQuotes([nas])).single;
      expect(
        row.quote.direction,
        ok ? MarketPriceDirection.up : MarketPriceDirection.unavailable,
      );
    });
  }
  test('호출 제한 대기 중인 작업과 대기 연장이 모두 다음 요청에 적용된다', () async {
    final limiter = FixedIntervalMarketRateLimiter(
      interval: const Duration(milliseconds: 25),
      rateLimitBackoff: const Duration(milliseconds: 80),
    );
    await limiter.waitTurn();
    final clock = Stopwatch()..start();
    final next = limiter.waitTurn().then((_) => clock.elapsedMilliseconds);
    final wait1 = limiter.backoffFor(
      const KisApiError('rate', code: 'EGW00201'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final from = clock.elapsedMilliseconds;
    final wait2 = limiter.backoffFor(const KisApiError('EGW00201'));
    final start = await next;
    await Future.wait([wait1, wait2]);
    expect(start - from, greaterThanOrEqualTo(74));
  });
  test('차트의 호출 제한은 거래소 대체 없이 시세 대기열에도 반영한다', () async {
    final limiter = FixedIntervalMarketRateLimiter(
      interval: Duration.zero,
      rateLimitBackoff: const Duration(milliseconds: 85),
    );
    final client = _Quotes({});
    final repo = KisMarketRepository(client: client, rateLimiter: limiter);
    final clock = Stopwatch()..start();
    await expectLater(
      repo.getChartBars(nas, MarketChartInterval.oneDay),
      throwsA(isA<KisApiError>()),
    );
    await limiter.waitTurn();
    expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(78));
    expect(client.calls, 1);
  });

  for (final failKis in [true, false]) {
    test('연결 확인 실패 후 한 번의 재시도로 복구한다 · KIS 오류 $failKis', () async {
      var checks = 0;
      final healthy = _Prices(87);
      final c = ProviderContainer(
        overrides: [
          kisClientProvider.overrideWith((_) async {
            if (failKis && checks++ == 0) throw StateError(private);
            return null;
          }),
          kiwoomRepositoryProvider.overrideWith((_) async {
            if (!failKis && checks++ == 0) throw StateError(private);
            return healthy;
          }),
        ],
      );
      addTearDown(c.dispose);
      c.listen(selectedMarketQuoteProvider, (_, _) {}, fireImmediately: true);
      await flush(c);
      expect(c.read(selectedMarketQuoteProvider).hasError, isTrue);
      expect(checks, 1);
      final refresh = c.read(marketRefreshProvider);
      final a = refresh();
      final b = refresh();
      expect(identical(a, b), isTrue);
      await Future.wait([a, b]);
      await flush(c);
      expect(c.read(marketDataModeProvider).label, contains('키움'));
      expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 87);
      expect(checks, 2);
      expect(healthy.calls, 24);
      expect(c.exists(selectedMarketRealtimeTapeProvider), isFalse);
    });
  }

  test('KIS 설정을 다시 확인하는 동안 이전 키움 가격과 데모가 나타나지 않는다', () async {
    var calls = 0;
    final next = Completer<KisClient?>();
    final c = ProviderContainer(
      overrides: [
        kisClientProvider.overrideWith(
          (_) async => calls++ == 0 ? null : next.future,
        ),
        kiwoomRepositoryProvider.overrideWith((_) async => _Prices(93)),
      ],
    );
    addTearDown(c.dispose);
    c.listen(selectedMarketQuoteProvider, (_, _) {}, fireImmediately: true);
    await flush(c);
    expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 93);
    c.invalidate(kisClientProvider);
    await flush(c);
    expect(c.read(marketDataModeProvider).isDemo, isFalse);
    expect(c.read(selectedMarketQuoteProvider).valueOrNull, isNull);
    expect(c.read(sortedMarketWatchRowsProvider).valueOrNull, isNull);
    next.completeError(StateError(private));
    await flush(c);
    expect(c.read(selectedMarketQuoteProvider).hasError, isTrue);
    expect(c.read(selectedMarketQuoteProvider).valueOrNull, isNull);
    expect(c.read(marketDataModeProvider).isDemo, isFalse);
  });
  testWidgets('첫 프레임 전에 미설정 확인이 완료되면 첫 상세 조회부터 데모로 일치한다', (t) async {
    final kis = Completer<KisClient?>();
    final other = Completer<KiwoomRepository?>();
    final c = ProviderContainer(
      overrides: [
        kisClientProvider.overrideWith((_) => kis.future),
        kiwoomRepositoryProvider.overrideWith((_) => other.future),
      ],
    );
    addTearDown(c.dispose);
    final first = c.read(selectedMarketDetailSnapshotProvider.future);
    expect(c.read(marketDataModeProvider).isDemo, isFalse);
    kis.complete(null);
    other.complete(null);
    final detail = await first;
    expect(detail.status, MarketDataStatus.demo);
    expect(detail.quote?.price, 44.2);
    expect(c.read(marketDataModeProvider).isDemo, isTrue);
    // Drain the scheduler only after checking the first response.
    await t.pump(const Duration(milliseconds: 1));
  });

  for (final failed in [true, false]) {
    test('조회처 확인 직후 아직 가격을 기다리는 중이면 중복 갱신을 결합한다 · 복구 $failed', () async {
      final hold = Completer<void>();
      final source = _Prices(117, waitFor: hold.future);
      final ready = Completer<KiwoomRepository?>();
      var attempts = 0;
      final c = ProviderContainer(
        overrides: [
          kisClientProvider.overrideWith((_) async => null),
          kiwoomRepositoryProvider.overrideWith((_) async {
            if (failed && attempts++ == 0) throw StateError(private);
            return ready.future;
          }),
        ],
      );
      addTearDown(c.dispose);
      c.listen(selectedMarketQuoteProvider, (_, _) {}, fireImmediately: true);
      await flush(c);
      expect(c.read(selectedMarketQuoteProvider).hasError, failed);
      final refresh = c.read(marketRefreshProvider);
      final a = refresh();
      ready.complete(source);
      await flush(c);
      expect(c.read(marketDataModeProvider).label, contains('키움'));
      expect(source.calls, 1);
      final b = refresh();
      final joined = identical(a, b);
      await flush(c);
      hold.complete();
      await Future.wait([a, b]);
      expect(joined, isTrue);
      expect(source.calls, 24);
      expect(c.read(selectedMarketQuoteProvider).requireValue?.price, 117);
    });
  }

  test('키움 설정 읽기 실패 후 재시도 한 번으로 실제 의존 경로를 갱신한다', () async {
    var attempts = 0;
    final resume = Completer<void>();
    final c = ProviderContainer(
      overrides: [
        kisClientProvider.overrideWith((_) async => null),
        // Use the actual client and repository providers. The failure belongs
        // to configuration storage, not a mock of the final price source.
        kiwoomConfigProvider.overrideWith((_) async {
          if (++attempts == 1) throw StateError(private);
          await resume.future;
          return null;
        }),
      ],
    );
    addTearDown(c.dispose);
    final modes = <bool>[];
    c.listen(
      marketDataModeProvider,
      (_, mode) => modes.add(mode.isDemo),
      fireImmediately: true,
    );
    c.listen(selectedMarketQuoteProvider, (_, _) {}, fireImmediately: true);
    await flush(c);
    expect(c.read(selectedMarketQuoteProvider).hasError, isTrue);
    expect(c.read(kiwoomClientProvider).hasError, isTrue);
    expect(c.read(kiwoomRepositoryProvider).hasError, isTrue);
    final held = c.read(marketQuoteRepositoryProvider)!;
    final interval = c.read(selectedMarketChartIntervalProvider);
    for (final query in [
      () => held.getWatchQuotes([nas]),
      () => held.getChartBars(nas, interval),
      () => held.getIndicatorChartBars(nas),
    ]) {
      await expectLater(
        query(),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', '시세 연결 확인 실패'),
        ),
      );
    }
    expect(attempts, 1);
    final refresh = c.read(marketRefreshProvider);
    final a = refresh();
    final b = refresh();
    await flush(c);
    expect(identical(a, b), isTrue);
    expect(attempts, 2);
    expect(modes, isNot(contains(true)));
    expect(c.read(selectedMarketQuoteProvider).valueOrNull, isNull);
    expect(c.read(marketRealtimeIsDemoProvider), isFalse);
    resume.complete();
    await Future.wait([a, b]);
    await flush(c);
    expect(attempts, 2);
    expect(c.read(kiwoomRepositoryProvider).requireValue, isNull);
    expect(c.read(marketDataModeProvider).isDemo, isTrue);
    expect(c.read(marketWatchSnapshotProvider).requireValue, isNotEmpty);
  });
}
