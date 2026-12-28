import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_market_repository.dart';
import 'package:trade_bot/domain/indicators/indicator_models.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_bars.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'package:trade_bot/providers/indicator_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'support/market_samples.dart';

const daily = MarketChartInterval.oneDay;
const weekly = MarketChartInterval.oneWeek;
const monthly = MarketChartInterval.oneMonth;
MarketChartSource origin(
  MarketSymbol s, {
  String? exchange,
  MarketChartInterval interval = daily,
}) => (
  requested: s.listing,
  exchange: exchange ?? s.quoteExchangeCode,
  interval: interval,
);

MarketChartBar _bar(int n, {MarketChartSource? source, DateTime? time}) =>
    MarketChartBar(
      time: time ?? DateTime.utc(2026, 2, n),
      open: 100 + n * 1.0,
      high: 101 + n * 1.0,
      low: 99 + n * 1.0,
      close: 100 + n * 1.0,
      volume: 1000,
      source: source,
    );

class _Tagged extends SampleQuotes {
  _Tagged(this.swapped, {this.emptyBenchmark = false}) : super([]);
  final Set<String> swapped;
  final bool emptyBenchmark;
  final calls = <String>[];
  @override
  Future<List<MarketChartBar>> getChartBars(
    MarketSymbol symbol,
    MarketChartInterval interval,
  ) async {
    calls.add(symbol.normalizedSymbol);
    if (emptyBenchmark && symbol.normalizedSymbol == 'QQQ') return const [];
    final alternate = symbol.quoteExchangeCode == 'NAS' ? 'AMS' : 'NAS';
    final meta = origin(
      symbol,
      exchange: swapped.contains(symbol.normalizedSymbol) ? alternate : null,
      interval: interval,
    );
    return [for (int i = 0; i < 60; i++) _bar(60 - i, source: meta)];
  }

  @override
  Future<List<MarketChartBar>> getIndicatorChartBars(MarketSymbol symbol) =>
      getChartBars(symbol, daily);
}

class _Pages implements KisMarketClient {
  _Pages(this.replies);
  final List<Object> replies;
  final parameters = <Map<String, String>>[];

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  }) async {
    parameters.add(params);
    final next = replies.removeAt(0);
    if (next is Map<String, dynamic>) return next;
    throw next;
  }

  KisMarketRepository get repo => KisMarketRepository(
    client: this,
    now: () => DateTime.utc(2026, 2, 25),
    rateLimiter: FixedIntervalMarketRateLimiter(interval: Duration.zero),
  );
}

Map<String, dynamic> _row(int n) => {
  'xymd': '202602${n.toString().padLeft(2, '0')}',
  'open': '100.00',
  'high': '110',
  'low': '97.1',
  'clos': '109',
  'tvol': '1,234',
};
Map<String, dynamic> _page(List<int> days) => {
  'output2': days.map(_row).toList(),
};

void main() {
  setUpAll(zones.initializeTimeZones);
  for (final allowAlternate in [true, false]) {
    for (final minimumBars in [1, 320]) {
      test(
        '서울 오전 첫 페이지는 현지 날짜로 조회한다 · 대체 $allowAlternate, $minimumBars봉',
        () async {
          final now = tz.TZDateTime(
            tz.getLocation('Asia/Seoul'),
            2026,
            2,
            25,
            8,
          );
          final api = _Pages([
            _page([24, 25]),
            _page([22, 23]),
            _page([]),
          ]);
          final repo = KisMarketRepository(
            client: api,
            now: () => now,
            rateLimiter: FixedIntervalMarketRateLimiter(
              interval: Duration.zero,
            ),
          );
          final bars = await repo.getDailyChartBars(
            nas,
            minimumBars: minimumBars,
            allowAlternate: allowAlternate,
          );
          expect(bars.last.time, DateTime.utc(2026, 2, 25));
          expect(bars.last.time.isAfter(now), isTrue);
          expect(
            bars.map((b) => b.time.day),
            minimumBars == 1 ? [24, 25] : [22, 23, 24, 25],
          );
          expect(api.parameters.map((p) => p['EXCD']), everyElement('NAS'));
          expect(
            api.parameters.map((p) => p['BYMD']),
            minimumBars == 1
                ? ['20260225']
                : ['20260225', '20260223', '20260221'],
          );
        },
      );
    }
  }

  test('첫 페이지 대체 거래소가 후속 페이지까지 고정되고 빈 페이지에서 종료한다', () async {
    final api = _Pages([
      _page([]),
      _page([24, 25]),
      _page([23, 20]),
      _page([]),
      _page([15]),
    ]);
    final bars = await api.repo.getDailyChartBars(nas, minimumBars: 5);
    expect(api.parameters.map((p) => p['EXCD']), ['NAS', 'AMS', 'AMS', 'AMS']);
    expect(api.parameters.map((p) => p['BYMD']), [
      '20260225',
      '20260225',
      '20260223',
      '20260219',
    ]);
    expect(bars.map((e) => e.time.day), [20, 23, 24, 25]);
    expect(
      bars.map((e) => e.source),
      everyElement(origin(nas, exchange: 'AMS')),
    );
    expect(bars.first.volume, 1234);
    expect(bars.clear, throwsUnsupportedError);
    expect(api.replies, hasLength(1));
  });
  for (final (interval, code) in [
    (daily, '0'),
    (weekly, '1'),
    (monthly, '0'),
    (MarketChartInterval.oneYear, '2'),
  ]) {
    test('대체 거래소 응답에도 원래 요청 종목과 구간을 보존한다 $interval', () async {
      final api = _Pages([
        const KisApiError('unknown symbol', code: 'APBK0918'),
        _page([24, 25]),
      ]);
      final got = await api.repo.getChartBars(nas, interval);
      expect(got.last.source, origin(nas, exchange: 'AMS', interval: interval));
      expect(api.parameters.map((e) => e['GUBN']), [code, code]);
    });
  }
  for (final days in [
    [23, 24],
    [22, 25],
    [13, 26],
  ]) {
    for (final allowAlternate in [true, false]) {
      test(
        '조회한 이전 페이지가 잘못된 날짜를 반환하면 모든 일봉을 보류한다 · $days, 대체 $allowAlternate',
        () async {
          final api = _Pages([
            _page([24, 25]),
            _page(days),
          ]);
          await expectLater(
            api.repo.getDailyChartBars(
              nas,
              minimumBars: 4,
              allowAlternate: allowAlternate,
            ),
            throwsFormatException,
          );
          expect(api.parameters, hasLength(2));
        },
      );
    }
  }

  for (final (why, reply) in <(String, Map<String, dynamic>)>[
    ('페이지 없음', {}),
    ('항목 누락', {'output2': null}),
    (
      '배열 형식',
      {
        'output2': {'error': 'INTERNAL_DIAGNOSTIC'},
      },
    ),
    (
      '헤더 종목',
      {
        'output1': {'rsym': 'DNASOTHER'},
        ..._page([25]),
      },
    ),
    (
      '헤더 거래소',
      {
        'output1': {'rsym': 'DAMSEX'},
        ..._page([25]),
      },
    ),
    (
      '행 거래소',
      {
        'output2': [
          {..._row(10), 'rsym': 'DAMSEX'},
        ],
      },
    ),
    (
      '행 티커',
      {
        'output2': [
          {..._row(10), 'rsym': 'DNASOTHER'},
        ],
      },
    ),
    (
      '서명 있는 열',
      {
        'output2': [
          {..._row(10), 'xymd': '2026+210'},
        ],
      },
    ),
    (
      '빈 문자열',
      {
        'output2': [
          {..._row(10), 'clos': ''},
        ],
      },
    ),
    (
      '시가 누락',
      {
        'output2': [
          {..._row(10), 'open': null},
        ],
      },
    ),
    (
      '거래량 잘못된 쉼표',
      {
        'output2': [
          {..._row(10), 'tvol': '12,34'},
        ],
      },
    ),
  ]) {
    test('비정상 응답에서 거래소를 바꿔 재요청하지 않는다 · $why', () async {
      final api = _Pages([
        reply,
        _page([23]),
      ]);
      await expectLater(
        api.repo.getChartBars(nas, daily),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            isNot(contains('INTERNAL_DIAGNOSTIC')),
          ),
        ),
      );
      expect(api.parameters, hasLength(1));
    });
  }

  for (final (why, other) in <(String, MarketChartBar)>[
    ('증빙 없음', _bar(2)),
    ('조회 종목', _bar(2, source: origin(defaultMarketSymbols.first))),
    ('다른 구간', _bar(2, source: origin(nas, interval: weekly))),
    ('다른 거래소', _bar(2, source: origin(nas, exchange: 'NYS'))),
    (
      '날짜 시각 중복',
      _bar(2, time: DateTime.utc(2026, 2, 1, 23), source: origin(nas)),
    ),
    ('년 범위', _bar(2, time: DateTime.utc(1899, 12, 31), source: origin(nas))),
  ]) {
    test('모든 봉의 출처와 거래일은 하나씩 검증한다 · $why', () {
      expect(
        () => checkedMarketBars(
          [_bar(1, source: origin(nas)), other],
          symbol: nas,
          interval: daily,
          allowAlternate: true,
        ),
        throwsFormatException,
      );
    });
  }

  test('출처가 모두 없어도 실제 조회의 기본 검증을 통과하지 않는다', () {
    expect(
      () => checkedMarketBars([_bar(1), _bar(2)], symbol: nas, interval: daily),
      throwsFormatException,
    );
    expect(
      () => checkedMarketBars(
        [_bar(2, source: origin(nas, exchange: 'ABC'))],
        symbol: nas,
        interval: daily,
        allowAlternate: true,
      ),
      throwsFormatException,
    );
  });

  ProviderContainer scope(_Tagged repo) {
    final c = ProviderContainer(
      overrides: [
        marketQuoteRepositoryProvider.overrideWithValue(repo),
        selectedMarketSymbolProvider.overrideWith((_) => nas),
        fredApiRepositoryProvider.overrideWith((_) async => null),
        cboeMarketStatisticsRepositoryProvider.overrideWithValue(null),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('대체 거래소 자료는 출처가 있는 차트만 허용하며 선택 종목의 지표 계산은 차단한다', () async {
    final repo = _Tagged({'EX'});
    final c = scope(repo);
    final bars = await c.read(selectedMarketChartBarsProvider.future);
    expect(bars, hasLength(60));
    expect(bars.first.time, DateTime.utc(2026, 2, 1));
    expect(bars.first.source, origin(nas, exchange: 'AMS'));
    expect(bars.clear, throwsUnsupportedError);
    await expectLater(
      c.read(selectedMarketPairProvider.future),
      throwsFormatException,
    );
    expect(repo.calls, ['EX', 'EX']);
  });
  test('주 거래소의 비교 일봉이 비면 자료 부족을 표시하고 단독 지표는 유지한다', () async {
    final repo = _Tagged({}, emptyBenchmark: true);
    final c = scope(repo);
    final result = await c.read(selectedMarketPairProvider.future);
    expect(result!.benchmarkFailed, isFalse);
    expect(result.benchmarkBars, isEmpty);
    final statuses = await c.read(selectedIndicatorStatusesProvider.future);
    expect(
      statuses
          .singleWhere((s) => s.family == IndicatorFamily.macd)
          .availability,
      IndicatorAvailability.available,
    );
    expect(
      statuses
          .singleWhere((s) => s.family == IndicatorFamily.relativeStrength)
          .availability,
      IndicatorAvailability.unavailable,
    );
    expect(statuses.first.dataContext!.benchmarkAsOf, isNull);
    expect(repo.calls, ['EX', 'QQQ']);
  });
  test('비교 대상을 대체 조회하면 절대 지표는 유지하고 상대 비교는 보류한다', () async {
    final c = scope(_Tagged({'QQQ'}));
    final result = await c.read(selectedMarketPairProvider.future);
    expect(result!.benchmarkFailed, isTrue);
    expect(result.bars, hasLength(60));
    expect(result.benchmarkBars, isEmpty);
    expect(result.bars.first.source, origin(nas));
    expect(await c.read(selectedIndicatorStatusesProvider.future), isNotEmpty);
  });

  for (final swap in [false, true]) {
    test('거시 지표 입력에서 대체 거래소의 ETF만 제외한다 · $swap', () async {
      final c = scope(_Tagged(swap ? {'QQQ'} : {}));
      final dashboard = await c.read(macroDashboardProvider.future);
      final breadth = dashboard.statuses.singleWhere(
        (e) => e.id == MacroIndicatorId.marketBreadth,
      );
      expect(breadth.isAvailable, isTrue);
      expect(breadth.valueLabel, swap ? '3/3' : '4/4');
    });
  }
  test('1M은 시각이 아니라 표시된 거래일로 잘라 원본 순서와 값은 그대로 보존한다', () async {
    final raw = [
      for (int day = 55; day > 0; day--)
        _bar(
          day,
          time: DateTime.utc(2026, 2, day, day == 55 ? 18 : 1),
          source: origin(nas, interval: monthly),
        ),
    ];
    final c = ProviderContainer(
      overrides: [
        marketQuoteRepositoryProvider.overrideWithValue(
          SampleQuotes([], bars: raw),
        ),
        selectedMarketSymbolProvider.overrideWith((_) => nas),
        selectedMarketChartIntervalProvider.overrideWith((_) => monthly),
      ],
    );
    addTearDown(c.dispose);
    final bars = await c.read(selectedMarketChartBarsProvider.future);
    expect(bars.first, raw[31]);
    expect(bars.last, raw.first);
    expect(bars.length, 32);
    expect(bars.clear, throwsUnsupportedError);
    raw.clear();
    expect(bars, hasLength(32));
  });
}
