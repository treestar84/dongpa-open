import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kiwoom/kiwoom_connection_probe.dart';
import 'package:trade_bot/domain/account/account_models.dart';

void main() {
  test(
    'failed account query is not skipped as successful connection',
    () async {
      await expectLater(
        runKiwoomConnectionProbe(
          testAuth: () async {},
          getBalance: () async => throw const NetworkError('offline'),
          getCurrentPrice: ({required symbol, required exchange}) async =>
              const CurrentPrice(
                symbol: 'SOXL',
                price: 30,
                previousClose: 29,
                changeRate: 1,
              ),
          getOrderableAmount:
              ({required symbol, required exchange, required price}) async =>
                  const OrderableAmount(
                    currency: 'USD',
                    orderableAmountUsd: 100,
                    maxOrderableQty: 3,
                    exchangeRate: 1300,
                  ),
        ),
        throwsA(isA<BusinessError>()),
      );
    },
  );
  test(
    'quote/orderability failure is not successful token-only connection',
    () async {
      await expectLater(
        runKiwoomConnectionProbe(
          testAuth: () async {},
          getCurrentPrice: ({required symbol, required exchange}) async =>
              throw const ParseError('bad price'),
          getOrderableAmount:
              ({required symbol, required exchange, required price}) async =>
                  throw StateError('unreachable'),
        ),
        throwsA(isA<BusinessError>()),
      );
    },
  );
  test('SOXL is probed on AMEX with valid zero orderability', () async {
    final exchanges = <String>[];
    final result = await runKiwoomConnectionProbe(
      testAuth: () async {},
      getCurrentPrice: ({required symbol, required exchange}) async {
        exchanges.add(exchange);
        return CurrentPrice(
          symbol: symbol,
          price: 30,
          previousClose: 29,
          changeRate: 1,
        );
      },
      getOrderableAmount:
          ({required symbol, required exchange, required price}) async {
            exchanges.add(exchange);
            return const OrderableAmount(
              currency: 'USD',
              orderableAmountUsd: 0,
              maxOrderableQty: 0,
              exchangeRate: 1300,
            );
          },
    );
    expect(exchanges, ['AMEX', 'AMEX']);
    expect(result.skippedOptionalCheck, false);
  });
}
