import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_connection_probe.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/kis_config.dart';

void main() {
  const balance = AccountBalance(
    cashUsd: 1000,
    totalEvalUsd: 0,
    unrealizedPnlUsd: 0,
    positions: [],
  );

  group('runKisConnectionProbe', () {
    test('passes normal auth, balance, price, and orderable flow', () async {
      final result = await runKisConnectionProbe(
        testAuth: () async {},
        getBalance: () async => balance,
        getCurrentPrice: ({required symbol, required exchange}) async =>
            CurrentPrice(
              symbol: symbol,
              price: 45,
              previousClose: 44,
              changeRate: 1,
            ),
        getOrderableAmount:
            ({required symbol, required exchange, required price}) async =>
                const OrderableAmount(
                  currency: 'USD',
                  orderableAmountUsd: 900,
                  maxOrderableQty: 20,
                  exchangeRate: 1300,
                ),
      );

      expect(result.skippedOptionalCheck, isFalse);
      expect(result.successMessage, '연결 검증 완료 — 필수 조회 흐름 통과');
      expect(
        result.steps.map((step) => step.status),
        everyElement(KisProbeStepStatus.pass),
      );
      expect(result.steps.map((step) => step.label), [
        '토큰 발급',
        '잔고 조회',
        '현재가 조회',
        '주문가능조회',
      ]);
    });

    test('records KIS USD/KRW exchange-rate lookup when provided', () async {
      final result = await runKisConnectionProbe(
        testAuth: () async {},
        getUsdKrwRate: () async => 1320,
        getBalance: () async => balance,
        getCurrentPrice: ({required symbol, required exchange}) async =>
            const CurrentPrice(
              symbol: 'AAPL',
              price: 200,
              previousClose: 199,
              changeRate: 1,
            ),
        getOrderableAmount:
            ({required symbol, required exchange, required price}) async =>
                const OrderableAmount(
                  currency: 'USD',
                  orderableAmountUsd: 900,
                  maxOrderableQty: 4,
                  exchangeRate: 1320,
                ),
      );

      expect(result.steps.map((step) => step.label), contains('환율 조회'));
      expect(
        result.steps.singleWhere((step) => step.label == '환율 조회').detail,
        '1 USD = ₩1320',
      );
    });

    test('can require pending and filled account APIs in the probe', () async {
      final result = await runKisConnectionProbe(
        testAuth: () async {},
        getBalance: () async => balance,
        getPendingOrders: () async => const [
          PendingOrder(
            orderNo: '1',
            symbol: 'AAPL',
            exchange: 'NASD',
            side: 'buy',
            qty: '1',
            remainingQty: '1',
            price: 100,
            orderTime: '010203',
          ),
        ],
        getFilledOrders: ({required fromDate, required toDate}) async {
          expect(fromDate, '20260424');
          expect(toDate, '20260523');
          return const [];
        },
        now: DateTime(2026, 5, 23),
        getCurrentPrice: ({required symbol, required exchange}) async =>
            const CurrentPrice(
              symbol: 'AAPL',
              price: 200,
              previousClose: 199,
              changeRate: 1,
            ),
        getOrderableAmount:
            ({required symbol, required exchange, required price}) async =>
                const OrderableAmount(
                  currency: 'USD',
                  orderableAmountUsd: 900,
                  maxOrderableQty: 4,
                  exchangeRate: 1300,
                ),
      );

      expect(result.steps.map((step) => step.label), [
        '토큰 발급',
        '잔고 조회',
        '미체결 조회',
        '체결내역 조회',
        '현재가 조회',
        '주문가능조회',
      ]);
    });

    test('retries AAPL when SOXL orderable product is unavailable', () async {
      final attemptedOrderableSymbols = <String>[];
      final result = await runKisConnectionProbe(
        testAuth: () async {},
        getBalance: () async => balance,
        symbols: const ['SOXL', 'AAPL'],
        getCurrentPrice: ({required symbol, required exchange}) async =>
            CurrentPrice(
              symbol: symbol,
              price: symbol == 'SOXL' ? 45 : 200,
              previousClose: 0,
              changeRate: 0,
            ),
        getOrderableAmount:
            ({required symbol, required exchange, required price}) async {
              attemptedOrderableSymbols.add(symbol);
              if (symbol == 'SOXL') throw const KisApiError('상품이 없습니다.');
              return const OrderableAmount(
                currency: 'USD',
                orderableAmountUsd: 1200,
                maxOrderableQty: 6,
                exchangeRate: 1350,
              );
            },
      );

      expect(result.skippedOptionalCheck, isFalse);
      expect(attemptedOrderableSymbols, ['SOXL', 'AAPL']);
      expect(result.steps.last.status, KisProbeStepStatus.pass);
      expect(result.steps.last.detail, contains('AAPL 기준'));
    });

    test(
      'skips current price and orderable when probe products are unavailable',
      () async {
        final result = await runKisConnectionProbe(
          testAuth: () async {},
          getBalance: () async => balance,
          getCurrentPrice: ({required symbol, required exchange}) async =>
              throw const KisApiError('상품이 없습니다.'),
          getOrderableAmount:
              ({required symbol, required exchange, required price}) async =>
                  fail(
                    'orderable must not run without a resolved price product',
                  ),
        );

        expect(result.skippedOptionalCheck, isTrue);
        expect(result.successMessage, contains('상품 기반 선택 검증은 생략'));
        expect(
          result.steps.where(
            (step) => step.status == KisProbeStepStatus.skipped,
          ),
          hasLength(2),
        );
        expect(result.steps.last.label, '주문가능조회');
      },
    );

    test(
      'skips only orderable when the resolved symbol is unavailable there',
      () async {
        final result = await runKisConnectionProbe(
          testAuth: () async {},
          getBalance: () async => balance,
          getCurrentPrice: ({required symbol, required exchange}) async =>
              CurrentPrice(
                symbol: symbol,
                price: 45,
                previousClose: 44,
                changeRate: 1,
              ),
          getOrderableAmount:
              ({required symbol, required exchange, required price}) async =>
                  throw const KisApiError('상품이 없습니다.'),
        );

        expect(result.skippedOptionalCheck, isTrue);
        expect(result.steps.last.status, KisProbeStepStatus.skipped);
        expect(result.steps.last.detail, contains('선택 검증을 생략'));
      },
    );

    test(
      'does not hide product errors from required balance/account validation',
      () async {
        expect(
          () => runKisConnectionProbe(
            testAuth: () async {},
            getBalance: () async => throw const KisApiError('상품이 없습니다.'),
            getCurrentPrice: ({required symbol, required exchange}) async =>
                const CurrentPrice(
                  symbol: 'AAPL',
                  price: 200,
                  previousClose: 199,
                  changeRate: 1,
                ),
            getOrderableAmount:
                ({required symbol, required exchange, required price}) async =>
                    const OrderableAmount(
                      currency: 'USD',
                      orderableAmountUsd: 900,
                      maxOrderableQty: 20,
                      exchangeRate: 1300,
                    ),
          ),
          throwsA(isA<KisApiError>()),
        );
      },
    );
  });

  group('KisConfig.isConfigured', () {
    test(
      'requires app secret and account product code before creating a client',
      () {
        const complete = KisConfig(
          environment: 'mock',
          appkey: 'appkey',
          appsecret: 'secret',
          accountNo: '12345678',
          accountProductCode: '01',
        );

        expect(complete.isConfigured, isTrue);
        expect(
          const KisConfig(
            environment: 'mock',
            appkey: 'appkey',
            appsecret: '',
            accountNo: '12345678',
            accountProductCode: '01',
          ).isConfigured,
          isFalse,
        );
        expect(
          const KisConfig(
            environment: 'mock',
            appkey: 'appkey',
            appsecret: 'secret',
            accountNo: '12345678',
            accountProductCode: '',
          ).isConfigured,
          isFalse,
        );
      },
    );
  });
}
