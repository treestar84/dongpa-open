import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/domain/macro/macro_models.dart';
import 'package:trade_bot/domain/market/market_models.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/macro_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';

import 'support/market_samples.dart';

enum _Response { alternate, error, empty, missingQqq }

// Exercise the real repository choice and request limiter. The synthetic
// transport has no credentials, network adapter or order methods.
class _PriceSource implements KisClient {
  _PriceSource([this.response = _Response.alternate]);
  final _Response response;
  final requests = <MarketListing>[];
  final modes = <String?>[];
  @override
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  }) async {
    final symbol = params['SYMB']!;
    final venue = params['EXCD']!;
    requests.add((ticker: symbol, exchange: venue));
    modes.add(params['GUBN']);
    if (response == _Response.error ||
        (response == _Response.missingQqq && symbol == 'QQQ')) {
      throw const KisApiError('no result', code: 'APBK0918');
    }
    if (response == _Response.empty ||
        (response == _Response.alternate &&
            (venue != 'AMS' || requests.length > 2))) {
      return {'output2': []};
    }
    final count = response == _Response.missingQqq ? 60 : 2;
    return {
      'output1': {'rsym': 'D$venue$symbol'},
      'output2': [
        for (int day = 1; day <= count; day++)
          {
            'xymd': dateCompact(DateTime.utc(2026, 2, day)),
            'open': '${100 + day}',
            'clos': '${101 + day}',
            'high': '${103 + day}',
            'low': '${95 + day}',
            'tvol': '900',
          },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Only synthetic daily prices are available');
}

ProviderContainer _container(_PriceSource source) {
  final c = ProviderContainer(
    overrides: [
      kisClientProvider.overrideWith((_) async => source),
      selectedMarketSymbolProvider.overrideWith((_) => nas),
      fredApiRepositoryProvider.overrideWith((_) async => null),
      cboeMarketStatisticsRepositoryProvider.overrideWithValue(null),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  for (final apiError in [false, true]) {
    test('종목 지표는 요청한 거래소만 조회한다 · API 오류 $apiError', () async {
      final source = _PriceSource(
        apiError ? _Response.error : _Response.alternate,
      );
      final c = _container(source);
      final live = await c.read(resolvedMarketSourceProvider.future);
      final request = live!.getIndicatorChartBars(nas);
      if (apiError) {
        await expectLater(request, throwsA(isA<KisApiError>()));
      } else {
        expect(await request, isEmpty);
      }
      expect(source.requests, [nas.listing]);
      expect(source.modes, ['0']);
    });
  }

  test('가격 차트는 대체 거래소를 포함하며 지표와 구별한다', () async {
    final source = _PriceSource();
    final c = _container(source);
    final bars = await c.read(selectedMarketChartBarsProvider.future);
    expect(source.requests, [nas.listing, ams.listing]);
    expect(source.modes, ['0', '0']);
    expect(bars, hasLength(2));
    expect(bars.first.source?.requested, nas.listing);
    expect(bars.first.source?.exchange, 'AMS');
  });

  for (final response in [
    _Response.empty,
    _Response.error,
    _Response.missingQqq,
  ]) {
    test(
      '거시 ETF는 자료 부족이나 실패 때 각 티커의 원 거래소만 한 번씩 조회한다 · ${response.name}',
      () async {
        final source = _PriceSource(response);
        final c = _container(source);
        final dashboard = await c.read(macroDashboardProvider.future);
        expect(dashboard.statuses, isNotEmpty);
        expect(source.requests, hasLength(15));
        expect(source.modes, everyElement('0'));
        final byTicker = {
          for (final request in source.requests)
            request.ticker: request.exchange,
        };
        expect(byTicker, hasLength(15));
        expect(byTicker['SPY'], 'AMS');
        expect(byTicker['QQQ'], 'NAS');
        expect(byTicker['IWM'], 'AMS');
        final breadth = dashboard.statuses.singleWhere(
          (status) => status.id == MacroIndicatorId.marketBreadth,
        );
        if (response == _Response.missingQqq) {
          expect(breadth.isAvailable, isTrue);
          expect(breadth.valueLabel, '3/3');
        } else {
          expect(breadth.isAvailable, isFalse);
        }
      },
    );
  }
}
