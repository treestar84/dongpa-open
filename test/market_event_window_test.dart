import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_realtime_client.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/data/market/market_tape.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late TapeFeed feed;
  late ProviderContainer scope;
  late ProviderSubscription<AsyncValue<List<MarketRealtimeEvent>>> tape;
  List<MarketRealtimeEvent> snapshot() => tape.read().valueOrNull ?? const [];
  List<MarketTradeTick> ticks() =>
      snapshot().whereType<MarketTradeTickEvent>().map((e) => e.tick).toList();
  setUp(() async {
    feed = TapeFeed();
    scope = ProviderContainer(
      overrides: [
        marketQuoteRepositoryProvider.overrideWithValue(
          SampleQuotes([exampleRow(nas, 104), exampleRow(ams, 97)]),
        ),
        marketRealtimeClientProvider.overrideWithValue(feed),
        selectedMarketSymbolProvider.overrideWith((_) => nas),
      ],
    );
    tape = scope.listen(
      selectedMarketRealtimeTapeProvider,
      (_, _) {},
      fireImmediately: true,
    );
    await _flush();
  });
  tearDown(() async {
    tape.close();
    scope.dispose();
    await feed.dispose();
  });
  test('수량·가격·거래소가 맞지 않는 건은 제외하고 거래소 별칭과 동일 체결은 보존한다', () async {
    const alias = MarketSymbol(symbol: ' ex  ', name: '별칭', exchange: 'NASDAQ');
    final repeated = exampleTick(7, symbol: alias);
    feed.stream
      ..add(exampleTick(99, symbol: ams))
      ..add(exampleTick(98, symbol: defaultMarketSymbols.first))
      ..add(exampleTick(0))
      ..add(exampleTick(-1))
      ..add(exampleTick(1, price: double.infinity))
      ..add(exampleTick(2, price: double.nan))
      ..add(exampleTick(3, price: 0))
      ..add(exampleTick(4, price: -8))
      ..add(repeated)
      ..add(repeated)
      ..add(exampleTick(9, time: stamp.subtract(const Duration(hours: 1))));
    await _flush();
    expect(ticks().map((e) => e.quantity), [7, 7, 9]);
  });
  test('0·1·199·200·201·5000건에서 최근 200건과 마지막 호가를 독립적으로 유지한다', () async {
    expect(snapshot(), isEmpty);
    feed.stream.add(levelOne);
    await _flush();
    expect(snapshot().whereType<MarketDepthSnapshotEvent>(), hasLength(1));
    var previous = 0;
    for (final end in [1, 199, 200, 201, 5000]) {
      for (var i = previous + 1; i <= end; i++) {
        feed.stream.add(exampleTick(i));
      }
      await _flush();
      final saved = snapshot();
      expect(ticks().map((e) => e.quantity), [
        for (int i = end > 200 ? end - 199 : 1; i <= end; i++) i,
      ]);
      expect(saved.whereType<MarketDepthSnapshotEvent>().single.levels, [
        ask,
        bid,
      ]);
      expect(saved.clear, throwsUnsupportedError);
      feed.stream.add(levelOne);
      await _flush();
      expect(snapshot().whereType<MarketDepthSnapshotEvent>(), hasLength(1));
      expect(saved.last, isA<MarketTradeTickEvent>());
      previous = end;
    }
    expect(ticks().first.quantity, 4801);
  });
  test('전달한 호가 목록을 나중에 수정해도 이전에 읽은 값과 새 창이 변하지 않는다', () async {
    final levels = [ask, bid];
    feed.stream.add(MarketDepthSnapshotEvent(symbol: nas, levels: levels));
    await _flush();
    final captured = snapshot().whereType<MarketDepthSnapshotEvent>().single;
    levels.clear();
    expect(captured.levels, [ask, bid]);
    expect(captured.levels.clear, throwsUnsupportedError);
    feed.stream.add(exampleTick(3));
    await _flush();
    expect(snapshot().whereType<MarketDepthSnapshotEvent>().single.levels, [
      ask,
      bid,
    ]);
  });
  test('다른 거래소의 중단은 무시하고 내 연결이 끊기면 이전 호가와 체결을 모두 비운다', () async {
    feed.stream
      ..add(levelOne)
      ..add(exampleTick(2))
      ..add(
        const MarketRealtimeUnavailableEvent(symbol: ams, reason: 'FOREIGN'),
      );
    await _flush();
    expect(snapshot(), hasLength(2));
    final previous = snapshot();
    feed.stream.add(
      const MarketRealtimeUnavailableEvent(
        symbol: nas,
        reason: 'SENSITIVE_ERROR',
      ),
    );
    await _flush();
    expect(ticks(), isEmpty);
    expect(snapshot().whereType<MarketDepthSnapshotEvent>(), isEmpty);
    expect(previous.whereType<MarketTradeTickEvent>(), hasLength(1));
    feed.stream.add(exampleTick(3));
    await _flush();
    expect(ticks().single.quantity, 3);
    expect(snapshot().whereType<MarketRealtimeUnavailableEvent>(), isEmpty);
  });
  test('선택을 전환하고 늦은 이전 체결이 와도 출처가 섞이지 않는다', () async {
    feed.stream
      ..add(levelOne)
      ..add(exampleTick(10));
    await _flush();
    scope.read(selectedMarketSymbolProvider.notifier).state = ams;
    await _flush();
    expect(snapshot().whereType<MarketTradeTickEvent>(), isEmpty);
    feed.stream
      ..add(exampleTick(20, symbol: ams))
      ..add(exampleTick(8));
    await _flush();
    expect(ticks().map((t) => t.quantity), [20]);
    expect(feed.subscriptions, [nas, ams]);
  });
  test('시세 스트림 오류에서 이전 값을 가리고 오류 원문을 내보내지 않는다', () async {
    feed.stream
      ..add(exampleTick(100))
      ..addError(StateError('SENSITIVE_ERROR'));
    await _flush();
    expect(ticks(), isEmpty);
    expect(
      tape.read().error?.toString() ?? '',
      isNot(contains('SENSITIVE_ERROR')),
    );
  });
  test('실제 연결을 흉내 낸 스트림이 조용히 닫혀도 예전 체결을 현재로 두지 않는다', () async {
    feed.stream.add(exampleTick(1));
    await _flush();
    expect(ticks(), hasLength(1));
    await feed.stream.close();
    await _flush();
    expect(ticks(), isEmpty);
  });
  test('타임스탬프 범위를 벗어나거나 빈 종목이면 체결로 세지 않는다', () async {
    feed.stream
      ..add(exampleTick(1, time: DateTime.utc(0)))
      ..add(exampleTick(2, time: DateTime.utc(10000)))
      ..add(exampleTick(3, time: DateTime.utc(2028, 2, 29)));
    await _flush();
    expect(ticks().single.quantity, 3);
    const blank = MarketSymbol(symbol: ' ', exchange: 'NAS', name: '없음');
    final last = await watchMarketTape(feed, blank).single;
    expect(last.disconnected, isTrue);
    expect(last.received, 0);
    expect(feed.subscriptions, [nas]);
  });
  test('구독 종료와 교체는 이벤트가 없을 때도 즉시 원본 연결을 해제한다', () async {
    final client = _Observer();
    final c = ProviderContainer(
      overrides: [
        marketQuoteRepositoryProvider.overrideWithValue(SampleQuotes([])),
        marketRealtimeClientProvider.overrideWithValue(client),
        selectedMarketSymbolProvider.overrideWith((_) => nas),
      ],
    );
    final sub = c.listen(
      selectedMarketRealtimeTapeProvider,
      (_, _) {},
      fireImmediately: true,
    );
    await _flush();
    expect(client.active, 1);
    for (var i = 0; i < 12; i++) {
      c.read(selectedMarketSymbolProvider.notifier).state = i.isEven
          ? ams
          : nas;
      await c.pump();
      await _flush();
      expect(client.active, 1);
    }
    sub.close();
    c.dispose();
    await _flush();
    expect(client.active, 0);
    expect(client.calls, 13);
    await client.dispose();
  });
  test('구독을 시작하지 못한 연결은 미확인 처리하고 오류 원문은 숨긴다', () async {
    final last = await watchMarketTape(_Observer(fail: true), nas).last;
    expect(last.disconnected, isTrue);
    expect(last.received, 0);
    expect(
      (last.single as MarketRealtimeUnavailableEvent).reason,
      isNot(contains('PRIVATE_DETAIL')),
    );
  });

  test('데모만 정상 종료한 뒤의 표본을 유지한다', () async {
    final finite = FixtureMarketRealtimeClient(
      ticksBySymbol: {
        'EX': [exampleTick(9).tick],
      },
      depthBySymbol: {
        'EX': [ask, bid],
      },
    );
    final last = await watchMarketTape(finite, nas).last;
    expect(last.newest.single.quantity, 9);
    expect(last.first, isA<MarketDepthSnapshotEvent>());
    expect(last.disconnected, isFalse);
    await finite.dispose();
  });
}

class _Observer implements MarketRealtimeClient {
  _Observer({this.fail = false});
  final bool fail;
  int active = 0, calls = 0;
  final List<StreamController<MarketRealtimeEvent>> _streams = [];
  @override
  Stream<MarketRealtimeEvent> watchSymbol(MarketSymbol symbol) {
    if (fail) throw StateError('PRIVATE_DETAIL');
    calls++;
    final c = StreamController<MarketRealtimeEvent>(
      onListen: () {
        active++;
      },
      onCancel: () {
        active--;
      },
    );
    _streams.add(c);
    return c.stream;
  }

  @override
  Future<void> dispose() async {
    for (final c in _streams) {
      await c.close();
    }
  }
}
