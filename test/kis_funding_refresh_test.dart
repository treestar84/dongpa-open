import 'support/account_scope_fixture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/providers/account_reconciliation_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kis_funding_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

class _Repo extends Mock implements KisRepository {}

void main() {
  _Repo repo({double amount = 0, String currency = 'USD', double price = 40}) {
    final r = _Repo();
    when(() => r.getCurrentPrice(symbol: 'SOXL', exchange: 'AMEX')).thenAnswer(
      (_) async => CurrentPrice(
        symbol: 'SOXL',
        price: price,
        previousClose: 39,
        changeRate: 0,
      ),
    );
    when(
      () => r.getOrderableAmount(
        symbol: 'SOXL',
        exchange: 'AMEX',
        price: any(named: 'price'),
      ),
    ).thenAnswer(
      (_) async => OrderableAmount(
        currency: currency,
        orderableAmountUsd: amount,
        maxOrderableQty: 10,
        exchangeRate: 1300,
      ),
    );
    return r;
  }

  test(
    'fresh funding checks USD amount without balance/RP conversion or orders',
    () async {
      final r = repo();
      final container = ProviderContainer(
        overrides: [kisRepositoryProvider.overrideWith((ref) async => r)],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(kisFundingCheckProvider, (_, _) {});
      addTearDown(subscription.close);
      final check = await container.read(kisFundingCheckProvider.future);
      expect(check.amount.orderableAmountUsd, 0);
      expect(check.price, 40);
      verify(
        () => r.getOrderableAmount(
          symbol: 'SOXL',
          exchange: 'AMEX',
          price: '40.0000',
        ),
      ).called(1);
      verifyNever(() => r.getBalance());
      verifyNever(
        () => r.submitOrder(
          symbol: any(named: 'symbol'),
          exchange: any(named: 'exchange'),
          side: any(named: 'side'),
          qty: any(named: 'qty'),
          price: any(named: 'price'),
        ),
      );
    },
  );
  test(
    'an unknown currency or price cannot show a verified USD funding result',
    () async {
      for (final r in [
        repo(currency: 'JPY'),
        repo(price: double.nan),
        repo(amount: -1),
      ]) {
        final c = ProviderContainer(
          overrides: [kisRepositoryProvider.overrideWith((ref) async => r)],
        );
        await expectLater(
          c.read(kisFundingCheckProvider.future),
          throwsA(isA<ParseError>()),
        );
        c.dispose();
      }
    },
  );
  test(
    'observation preserves RP facts and missing-cash status; old payloads preserve digest shape',
    () {
      final o = BrokerObservation(
        fromDate: '20261007',
        toDate: '20261008',
        observedAt: DateTime.utc(2026, 10, 8),
        balance: const AccountBalance(
          cashUsd: 0,
          cashUsdVerified: false,
          totalEvalUsd: 0,
          unrealizedPnlUsd: 0,
          positions: [],
          rpAmountKrw: 1000000,
          cmaAmountKrw: 500,
          accountTotalAssetsKrw: 1000500,
          rpIncludesPromissoryNotes: true,
          notices: ['RP source checked'],
        ),
        fills: [],
        pending: [],
      );
      final restored = BrokerObservation.fromJson(o.toJson());
      expect(restored.balance.cashUsdVerified, isFalse);
      expect(restored.balance.rpAmountKrw, 1000000);
      expect(restored.balance.cmaAmountKrw, 500);
      expect(restored.balance.accountTotalAssetsKrw, 1000500);
      expect(restored.toJson(), o.toJson());
      final legacy = Map<String, dynamic>.from(o.toJson())
        ..remove('cashUsdVerified')
        ..remove('rpAmountKrw')
        ..remove('cmaAmountKrw')
        ..remove('accountTotalAssetsKrw')
        ..remove('rpIncludesPromissoryNotes')
        ..remove('balanceNotices');
      expect(BrokerObservation.fromJson(legacy).toJson(), legacy);
    },
  );
  testWidgets(
    'phone RP panel displays settlement assets and refresh is read only, repeatable after conversion',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final r = repo();
      final snapshot = AccountSnapshot(
        environment: 'real',
        scopeKey: liveScope.key,
        fetchedAt: DateTime(2026, 10, 8),
        balance: const AccountBalance(
          cashUsd: 0,
          totalEvalUsd: 0,
          unrealizedPnlUsd: 0,
          positions: [],
          rpAmountKrw: 10000000,
          accountTotalAssetsKrw: 11000000,
          rpIncludesPromissoryNotes: true,
        ),
        pendingOrders: [],
        filledOrders: [],
      );
      var snapshots = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(
              clock: () => snapshot.fetchedAt,
              scope: liveScope,
            ),
            kisRepositoryProvider.overrideWith((ref) async => r),
            accountSnapshotProvider.overrideWith((ref) async {
              snapshots++;
              return snapshot;
            }),
            dongpaAccountReconciliationProvider.overrideWith(
              (ref) async => null,
            ),
            trackedOrdersProvider.overrideWith((ref) async => []),
            unknownOrderResolutionProvider.overrideWith((ref) async {}),
            kisConfigProvider.overrideWith(
              (ref) async => const KisConfig(
                environment: 'real',
                appkey: 'test',
                appsecret: 'test',
                accountNo: '12345678',
                accountProductCode: '01',
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: AccountTab())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('이 버튼은 조회만 합니다'), findsOneWidget);
      expect(find.textContaining('23:30~00:10 점검시간 제외'), findsOneWidget);
      expect(find.text('USD 잔액·주문 가능 금액 조회'), findsOneWidget);
      expect(find.text('예수금 전환 후 재조회'), findsNothing);
      expect(find.text('RP/발행어음 평가금액'), findsOneWidget);
      expect(find.text('₩10,000,000'), findsOneWidget);
      expect(find.text('계좌 전체자산 (결제 기준)'), findsOneWidget);
      expect(find.textContaining('통화별 USD 예수금: \$0.00'), findsOneWidget);
      verifyNever(
        () => r.getOrderableAmount(
          symbol: any(named: 'symbol'),
          exchange: any(named: 'exchange'),
          price: any(named: 'price'),
        ),
      );
      final button = find.byKey(const ValueKey('rp-funding-refresh'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('USD 주문 가능: \$0.00'), findsOneWidget);
      expect(
        find.textContaining('시간 제한이나 가입 요건 부족을 확정할 수 없습니다'),
        findsOneWidget,
      );
      expect(snapshots, 2);
      when(
        () => r.getOrderableAmount(
          symbol: 'SOXL',
          exchange: 'AMEX',
          price: any(named: 'price'),
        ),
      ).thenAnswer(
        (_) async => const OrderableAmount(
          currency: 'USD',
          orderableAmountUsd: 1000,
          maxOrderableQty: 25,
          exchangeRate: 1300,
        ),
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('USD 주문 가능: \$1000.00'), findsOneWidget);
      expect(snapshots, 3);
      when(
        () => r.getOrderableAmount(
          symbol: 'SOXL',
          exchange: 'AMEX',
          price: any(named: 'price'),
        ),
      ).thenThrow(const NetworkError('private broker response'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('통신 실패'), findsOneWidget);
      expect(find.textContaining('USD 주문 가능: \$1000.00'), findsNothing);
      expect(find.textContaining('private broker response'), findsNothing);
      verifyNever(
        () => r.submitOrder(
          symbol: any(named: 'symbol'),
          exchange: any(named: 'exchange'),
          side: any(named: 'side'),
          qty: any(named: 'qty'),
          price: any(named: 'price'),
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
