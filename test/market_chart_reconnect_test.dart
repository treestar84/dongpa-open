import 'dart:async';

import 'package:candlesticks/candlesticks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/kis_client.dart';
import 'package:trade_bot/presentation/market/market_chart_view.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/market_provider.dart';
import 'support/market_samples.dart';

/// Only the synthetic daily-price response is available. This exercises the
/// real repository selection and mapping, without credentials or transport.
final class _Daily implements KisClient {
  int calls = 0;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    required String trId,
    required Map<String, String> params,
  }) async {
    expect(params['SYMB'], 'EX');
    expect(params['EXCD'], 'NAS');
    calls++;
    return {
      'output1': {'rsym': 'DNASEX'},
      'output2': [
        for (final date in ['20261222', '20261223', '20261224'])
          {
            'xymd': date,
            'open': '100',
            'clos': (100 + calls).toString(),
            'high': '105',
            'low': '95',
            'tvol': '1200',
          },
      ],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Only synthetic charts are available');
}

void main() {
  for (final inspect in [true, false]) {
    testWidgets('같은 KIS 클라이언트 재연결 시 기존 ${inspect ? '가격 탐색' : '확대'} 응답을 폐기한다', (
      t,
    ) async {
      final client = _Daily();
      final ready = Completer<KisClient?>();
      int attempts = 0;
      int other = 0;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            kisClientProvider.overrideWith(
              (_) async => attempts++ == 0 ? client : ready.future,
            ),
            kiwoomRepositoryProvider.overrideWith((_) async {
              other++;
              return null;
            }),
            selectedMarketSymbolProvider.overrideWith((_) => nas),
          ],
          child: const MaterialApp(home: Scaffold(body: ChartView())),
        ),
      );
      await t.pumpAndSettle();
      final scope = ProviderScope.containerOf(
        t.element(find.byType(ChartView)),
        listen: false,
      );
      final now = scope.read(selectedMarketChartBarsProvider).requireValue;
      expect(now.first.source?.exchange, 'NAS');
      expect(now.last.close, 101);
      await t.tap(
        inspect
            ? find.byKey(const ValueKey('market-chart-inspect'))
            : find.byTooltip('캔들 차트 크게 보기'),
      );
      await t.pumpAndSettle();
      expect(find.text('EX · 1D'), findsOneWidget);
      scope.invalidate(kisClientProvider);
      await t.pump();
      await t.pump();
      expect(scope.read(marketDataModeProvider).checking, isTrue);
      expect(find.byType(Candlesticks), findsNothing);
      expect(find.byKey(const ValueKey('market-bar-reading')), findsNothing);
      expect(find.textContaining('닫은 뒤 새 자료'), findsOneWidget);
      // The production limiter uses a monotonic clock, not the widget clock.
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 270)),
      );
      ready.complete(client);
      await t.pumpAndSettle();
      expect(client.calls, 2);
      expect(other, 0);
      final latest = scope.read(selectedMarketChartBarsProvider).requireValue;
      expect(latest.last.close, 102);
      expect(find.textContaining('닫은 뒤 새 자료'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('market-chart-sheet-content')),
        findsNothing,
      );
      await t.tap(find.byKey(const ValueKey('market-chart-sheet-close')));
      await t.pumpAndSettle();
      expect(
        t.widget<Candlesticks>(find.byType(Candlesticks)).candles.first.close,
        102,
      );
      expect(t.takeException(), isNull);
    });
  }
}
