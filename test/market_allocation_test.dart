import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/backtest/backtest_price_service.dart';
import 'package:trade_bot/data/market/market_model_client.dart';
import 'package:trade_bot/data/market/official_market_data.dart';
import 'package:trade_bot/domain/bigloop/allocation_policy.dart';
import 'package:trade_bot/domain/bigloop/bigloop_models.dart';
import 'package:trade_bot/domain/bigloop/market_assessment.dart';
import 'package:trade_bot/domain/bigloop/market_evidence.dart';
import 'package:trade_bot/providers/market_allocation_provider.dart';
import 'support/market_review_fixture.dart';

void main() {
  setUpAll(tz.initializeTimeZones);
  final now = DateTime.utc(2026, 11, 30, 20, 30);
  const ids = ['new_reversion', 'new_trend'];
  late MarketEvidence pack;
  setUp(() => pack = evidenceFixture(now, ids: ids));

  test(
    'joint ETF exposure uses matched daily returns; a flat series gives no diversification estimate',
    () {
      PriceWindow window(List<double> p) => closeWindow(
        symbol: 'TEST',
        bars: [
          ('2026-11-24', p[0]),
          ('2026-11-25', p[1]),
          ('2026-11-27', p[2]),
        ],
        session: pack.session,
        lookback: 2,
      );
      final a = window([100, 110, 105]);
      expect(returnCorrelation(a, a)!.values['correlation'], closeTo(1, 1e-12));
      expect(
        returnCorrelation(a, window([100, 98, 105]))!.values['correlation'],
        closeTo(-1, 1e-12),
      );
      expect(returnCorrelation(a, window([100, 100, 100])), isNull);
    },
  );
  test('round-trip hurdle charges both commissions and a sell-side levy', () {
    final fee = modeledFees('example', '2026-11-27', .001, .0001);
    expect(fee.values['roundTripBreakEven'], closeTo(1.001 / .9989 - 1, 1e-12));
    expect(
      modeledFees('example', '2026-11-27', 0, 0).values['roundTripBreakEven'],
      0,
    );
    expect(
      () => modeledFees('example', '2026-11-27', double.nan, 0),
      throwsFormatException,
    );
  });
  test('early close, holiday, session rollover and clock reversal', () {
    expect(
      completedMarketSession(DateTime.utc(2026, 11, 27, 17, 59)),
      DateTime.utc(2026, 11, 25),
    );
    expect(
      completedMarketSession(DateTime.utc(2026, 11, 27, 18)),
      DateTime.utc(2026, 11, 27),
    );
    expect(pack.validAt(now.add(const Duration(minutes: 29))), isTrue);
    expect(pack.validAt(now.add(const Duration(minutes: 30))), isFalse);
    expect(pack.validAt(now.subtract(const Duration(seconds: 1))), isFalse);
    expect(pack.validAt(now.add(const Duration(hours: 1))), isFalse);
  });
  test(
    'only completed consecutive closes determine the feature values and their hash',
    () {
      const bars = [
        ('2026-11-24', 100.0),
        ('2026-11-25', 90.0),
        ('2026-11-27', 96.0),
      ];
      MarketFact fact(List<(String, double)> b) => closeWindow(
        symbol: 'SOXL',
        bars: b,
        session: pack.session,
        lookback: 2,
      ).fact;
      final f = fact([...bars, ('2026-11-30', 10000)]);
      expect(f.values['return'], closeTo(-.04, 1e-12));
      expect(f.values['trendEfficiency'], .25);
      expect(f.values['annualVolatility'], greaterThan(0));
      expect(f.values['drawdownFromWindowHigh'], closeTo(-.04, 1e-12));
      expect(f.digest, fact(bars.reversed.toList()).digest);
      for (final bad in [
        bars.sublist(1),
        [...bars, bars.last],
        [...bars.take(2), (bars.last.$1, 0.0)],
      ]) {
        expect(() => fact(bad), throwsFormatException);
      }
    },
  );
  test(
    'unverified, future and old official observations do not enter a proposal',
    () {
      final past = DateTime.utc(2026, 11, 25);
      MarketFact read(DateTime day, {bool cached = false}) =>
          officialMarketFact(
            OfficialMarketFeed.sofr,
            (
              observation: OfficialObservation(day, 4.2, now, 'digest'),
              cached: cached,
              notice: null,
            ),
            pack.policy,
            now,
          );
      expect(read(past).values['ratePercent'], 4.2);
      for (final day in [
        past.subtract(const Duration(days: 1)),
        DateTime.utc(2026, 12, 1),
      ]) {
        expect(() => read(day), throwsA(isA<BusinessError>()));
      }
      expect(() => read(past, cached: true), throwsA(isA<BusinessError>()));
    },
  );
  test(
    'strict market data path rejects wrong asset, unit, interval and duplicated session',
    () async {
      final seconds =
          DateTime.utc(2026, 11, 27, 14, 30).millisecondsSinceEpoch ~/ 1000;
      Future<List<(String, double)>> fetch({
        Map<String, Object> change = const {},
        bool duplicate = false,
      }) {
        final meta = {
          'symbol': 'SOXL',
          'currency': 'USD',
          'dataGranularity': '1d',
          'exchangeTimezoneName': 'America/New_York',
          ...change,
        };
        final client = MockClient(
          (req) async => http.Response(
            jsonEncode({
              'chart': {
                'result': [
                  {
                    'meta': meta,
                    'timestamp': [seconds, if (duplicate) seconds],
                    'indicators': {
                      'quote': [
                        {
                          'close': [90, if (duplicate) 91],
                        },
                      ],
                    },
                  },
                ],
              },
            }),
            200,
          ),
        );
        return BacktestPriceService(client: client).fetchDailyCloses(
          symbol: 'SOXL',
          start: now,
          end: now,
          requireVerifiedUsSeries: true,
        );
      }

      expect(await fetch(), [('2026-11-27', 90.0)]);
      for (final change in [
        {'symbol': 'TQQQ'},
        {'currency': 'KRW'},
        {'exchangeTimezoneName': 'UTC'},
        {'dataGranularity': '1h'},
      ]) {
        await expectLater(fetch(change: change), throwsException);
      }
      await expectLater(fetch(duplicate: true), throwsException);
    },
  );
  test(
    'rejects missing or extra strategy, stale evidence, missing citations, invalid score, orders and invalid abstention',
    () {
      for (final change in <Map<String, dynamic>>[
        {'evidenceHash': 'old'},
        {
          'scores': {ids.first: 1},
        },
        {
          'scores': {'extra': 1, ids.first: 1},
        },
        {'riskScale': double.nan},
        {
          'scores': {ids.first: 1.1, ids.last: 0},
        },
        {
          'evidenceIds': ['price.SOXL'],
        },
        {
          'evidenceIds': ['unverified'],
        },
        {
          'evidenceIds': ['vix', 'vix'],
        },
        {
          'order': {'quantity': 3},
        },
        {'action': 'abstain'},
      ]) {
        expect(() => assessmentFixture(pack, change), throwsFormatException);
      }
    },
  );
  AllocationPlan? plan(
    MarketAssessment? advice, {
    double dd = 1,
    bool paused = false,
    double budget = .5,
    DateTime? at,
    String? other,
  }) => computeAllocationPlan(
    dial: 50,
    riskBudgets: [
      RiskBudget(strategyId: ids.first, budget: budget),
      RiskBudget(strategyId: other ?? ids.last, budget: budget),
    ],
    sigmaByStrategy: {ids.first: .4, other ?? ids.last: .4},
    totalCapital: 10000,
    drawdownFactor: dd,
    currentNotionalByStrategy: const {},
    runModeByStrategy: {
      ids.first: 'operating',
      other ?? ids.last: paused ? 'paused' : 'operating',
    },
    asOf: at ?? now,
    planIdSeed: 'test',
    marketReview: advice,
  );
  double weight(AllocationPlan p, String id) =>
      p.allocations.singleWhere((a) => a.strategyId == id).targetWeight;
  test(
    'relative preference rotates a new pair; risk budget, drawdown and defense floor are respected',
    () {
      final advice = assessmentFixture(pack, {
        'scores': {ids.first: .25, ids.last: .75},
      });
      final p = plan(advice)!;
      expect(weight(p, ids.first), closeTo(.03125, 1e-10));
      expect(weight(p, ids.last), closeTo(.09375, 1e-10));
      expect(weight(p, bondStrategyId), .875);
      expect(weight(plan(advice, dd: .5)!, ids.last), closeTo(.046875, 1e-10));
      expect(weight(plan(advice, paused: true)!, ids.last), 0);
      expect(p.instrumentWeights, {'SOXL': .125});
      expect(
        AllocationPlan.fromJson(
          jsonDecode(jsonEncode(p.toJson())),
        ).instrumentWeights,
        p.instrumentWeights,
      );
      final saved = jsonDecode(p.archivedMarketDecision!);
      expect(saved['inputs'], pack.toJson());
      expect(saved['instructionsHash'], marketDigest(marketModelInstructions));
      expect(p.archivedMarketDecision, isNot(contains(modelFixture.apiKey)));
      expect(p.inputsHash, isNot(plan(null)!.inputsHash));
      expect(
        p.inputsHash,
        isNot(plan(assessmentFixture(pack, {'thesis': '근거 수정'}))!.inputsHash),
      );
      expect(plan(advice, other: 'unregistered'), isNull);
      expect(plan(advice, at: now.add(const Duration(hours: 1))), isNull);
    },
  );
  test('zero is an actual zero, abstention produces no candidate', () {
    for (final a in [
      assessmentFixture(pack, {'riskScale': 0}),
      assessmentFixture(pack, {
        'scores': {for (final id in ids) id: 0},
      }),
    ]) {
      expect(weight(plan(a)!, bondStrategyId), 1);
    }
    expect(
      weight(plan(assessmentFixture(pack), budget: 0)!, bondStrategyId),
      1,
    );
    final abstain = assessmentFixture(pack, {
      'action': 'abstain',
      'scores': <String, dynamic>{},
      'riskScale': 0,
    });
    expect(plan(abstain), isNull);
  });
  test(
    'request sends only public evidence to the configured endpoint and validates recorded response',
    () async {
      late RequestOptions request;
      var finish = 'stop';
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              request = o;
              h.resolve(
                Response(
                  requestOptions: o,
                  statusCode: 200,
                  data: jsonEncode({
                    'model': 'version-1',
                    'choices': [
                      {
                        'finish_reason': finish,
                        'message': {'content': jsonEncode(modelResponse(pack))},
                      },
                    ],
                  }),
                ),
              );
            },
          ),
        );
      final client = MarketModelClient(dio);
      expect((await client.analyze(modelFixture, pack)).model, 'version-1');
      expect(request.uri, modelFixture.endpoint);
      expect(request.followRedirects, isFalse);
      final json = jsonDecode(request.data['messages'][1]['content']);
      expect(json, {'evidenceHash': pack.hash, ...pack.toJson()});
      expect(jsonEncode(request.data), isNot(contains('fake-token')));
      expect(request.headers['Authorization'], 'Bearer fake-token');
      finish = 'length';
      await expectLater(
        client.analyze(modelFixture, pack),
        throwsA(isA<BusinessError>()),
      );
      for (final address in [
        'http://host/path',
        'https://token@host/path',
        'https://host/path?key=x',
        'https://host/path#token',
      ]) {
        expect(
          () => MarketModelConnection(address, 'model', ''),
          throwsFormatException,
        );
      }
    },
  );
}
