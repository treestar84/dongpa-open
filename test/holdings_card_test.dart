import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/data/account/account_section_history.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/presentation/account/account_money.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/presentation/account/holdings_card.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/currency_provider.dart';
import 'package:trade_bot/providers/account_read_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'support/account_scope_fixture.dart';

final _observed = DateTime.utc(2026, 12, 28, 2, 20);
const _soxl = Position(
  symbol: 'SOXL',
  exchange: 'AMEX',
  qty: '30',
  orderableQty: '0',
  avgPrice: 38,
  currentPrice: 40,
  evalUsd: 1200,
  pnlUsd: 60,
  name: '반도체 종목의 이름이 아주 길어도 읽을 수 있습니다',
);
const _second = Position(
  symbol: 'BROAD',
  exchange: 'NASD',
  qty: '10',
  avgPrice: 81,
  evalUsd: 800,
  pnlUsd: -10,
);
const _balance = AccountBalance(
  cashUsd: 7500,
  totalEvalUsd: 2000,
  reportedStockTotalUsd: '2000.00',
  unrealizedPnlUsd: 50,
  rpAmountKrw: 3200000,
  positions: [_second, _soxl],
);
const _search = ValueKey('holding-search');
Finder row(int index) => find.byKey(ValueKey('holding-row-$index'));
AccountBalance _list(List<Position> rows, {String? total = '2000'}) =>
    AccountBalance(
      cashUsd: 7500,
      totalEvalUsd: double.tryParse(total ?? '') ?? 2000,
      reportedStockTotalUsd: total,
      unrealizedPnlUsd: 50,
      positions: rows,
    );
Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

void _size(WidgetTester t) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(320, 760);
  t.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _pump(
  WidgetTester t, {
  AccountBalance balance = _balance,
  bool current = true,
  DisplayCurrency currency = DisplayCurrency.usd,
  double? rate,
}) async {
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: SingleChildScrollView(
              child: HoldingsCard(
                balance: balance,
                observedAt: _observed,
                current: current,
                money: AccountMoney(
                  requested: currency,
                  broker: BrokerId.kiwoom,
                  snapshotRate: rate,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  setUpAll(zones.initializeTimeZones);
  testWidgets(
    'small balances distinguish precision, totals and certified amount at 2x',
    (t) async {
      _size(t);
      Position item(String symbol, double usd) => Position(
        symbol: symbol,
        exchange: 'AMEX',
        qty: '1',
        avgPrice: 1,
        evalUsd: usd,
        pnlUsd: 0,
      );
      Future<void> pair(double a, double b, String report) =>
          _pump(t, balance: _list([item('A', a), item('B', b)], total: report));
      await pair(0.0025, 0.0025, '0.004999');
      expect(find.textContaining('0.005달러 미만'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await pair(0.009, 0.009, '0.01');
      expect(find.textContaining('0.05% 이상'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await pair(50.003, 50.003, '100.004');
      expect(find.textContaining('증권사 보고 USD \$100.00'), findsOneWidget);
      expect(find.textContaining('반올림 전 종목별 평가액 합계'), findsOneWidget);
      expect(find.textContaining('전체 주식 평가액'), findsNothing);
      expect(find.text('50.0%'), findsNWidgets(2));
      expect(t.takeException(), isNull);
      await _pump(
        t,
        balance: _list([item('LARGE', 1e15)], total: '1000000000000000.009'),
      );
      expect(find.textContaining('반올림 전 종목별 평가액 합계'), findsOneWidget);
      expect(find.textContaining('차이가 1센트 미만'), findsOneWidget);
      expect(find.text('100.0%'), findsOneWidget);
      expect(t.takeException(), isNull);
      await pair(50.003, 50.003, '100.006');
      expect(find.textContaining('전체 주식 평가액'), findsOneWidget);
      expect(find.textContaining('차이가 1센트 미만'), findsNothing);
      await pair(0.01, 99.99, '100');
      for (final (symbol, label) in [('A', '0.1% 미만'), ('B', '99.9% 초과')]) {
        expect(
          t.widget<Text>(find.text(label)).semanticsLabel,
          '$symbol AMEX 보유 비중 $label',
        );
      }
      expect(t.takeException(), isNull);
    },
  );
  for (final same in [true, false]) {
    testWidgets(
      '320dp history at 2x keeps only this account, with no active rates or orderable amounts · same=$same',
      (t) async {
        _size(t);
        final previous = _observed.subtract(const Duration(days: 1));
        final history = AccountSectionHistory(clock: () => _observed)
          ..remember(
            AccountSnapshot(
              scopeKey: same ? mockScope.key : 'kis:mock:foreign',
              environment: 'mock',
              fetchedAt: previous,
              displayUsdKrwRate: 1300,
              balance: _balance,
              pendingOrders: const [],
              filledOrders: const [],
            ),
          );
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              ...accountIdentityFixture(clock: () => _observed),
              accountSectionHistoryProvider.overrideWithValue(history),
              unknownOrderResolutionProvider.overrideWith((_) async {}),
              brokerObservationProvider.overrideWith((_) async => null),
              accountSnapshotProvider.overrideWith(
                (_) async => AccountSnapshot(
                  scopeKey: mockScope.key,
                  environment: 'mock',
                  fetchedAt: _observed,
                  displayUsdKrwRate: 1450,
                  balance: const AccountBalance(
                    cashUsd: 0,
                    totalEvalUsd: 0,
                    unrealizedPnlUsd: 0,
                    positions: [],
                  ),
                  pendingOrders: const [],
                  filledOrders: const [],
                  verifiedParts: const {
                    AccountQueryPart.pending,
                    AccountQueryPart.fills,
                  },
                  errors: const ['잔고 확인 실패'],
                ),
              ),
              displayCurrencyProvider.overrideWith((_) => DisplayCurrency.krw),
              accountSectionProvider.overrideWith(
                (_) => AccountSection.holdings,
              ),
            ],
            child: const MaterialApp(home: Scaffold(body: AccountTab())),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('보유 종목 확인 필요'), findsOneWidget);
        expect(find.textContaining('주문 가능'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.textContaining('₩'), findsNothing);
        expect(find.text('SOXL · AMEX'), same ? findsOneWidget : findsNothing);
        if (same) {
          expect(find.textContaining('마지막 확인'), findsOneWidget);
          await t.ensureVisible(find.byKey(_search));
          await t.enterText(find.byKey(_search), 'SOXL');
          await t.pumpAndSettle();
          expect(find.text('BROAD · NASD'), findsNothing);
          expect(find.text(r'평가액 $1,200.00'), findsOneWidget);
        } else {
          expect(find.byKey(_search), findsNothing);
          expect(find.text('이 계좌의 이전 정상 조회가 없습니다.'), findsOneWidget);
        }
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'readable at 320dp and 2x, reports zero, missing and both signs',
    (t) async {
      _size(t);
      await _pump(t);
      expect(find.text('보유 종목 (2)'), findsOneWidget);
      expect(find.text(r'보유 주식 USD $2,000.00'), findsOneWidget);
      expect(find.text('최대 비중 · SOXL (AMEX) 60.0%'), findsOneWidget);
      expect(find.text('주문 가능 0주'), findsOneWidget);
      expect(find.text('주문 가능 미제공'), findsOneWidget);
      expect(find.text('현재가 미제공'), findsOneWidget);
      expect(find.text(r'평가손익 -$10.00 (-1.23%)'), findsOneWidget);
      expect(find.text(r'평가손익 +$60.00 (+5.26%)'), findsOneWidget);
      expect(find.text(r'평균가 $38.00'), findsOneWidget);
      expect(find.text(r'현재가 $40.00'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
      for (final text in [
        r'평가액 $1,200.00',
        r'평가손익 +$60.00 (+5.26%)',
        '주문 가능 미제공',
      ]) {
        final target = find.text(text);
        await t.ensureVisible(target);
        await t.pumpAndSettle();
        final rect = t.getRect(target);
        expect(rect.left, greaterThanOrEqualTo(32));
        expect(rect.right, lessThanOrEqualTo(288));
      }
      expect(find.textContaining('취소'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'search across fields keeps the denominator and changing currency preserves filters',
    (t) async {
      _size(t);
      await _pump(t);
      final query = find.byKey(_search);
      await _tap(t, find.byKey(const ValueKey('holding-sort-profit')));
      expect(t.getTopLeft(row(1)).dy, lessThan(t.getTopLeft(row(0)).dy));
      await t.ensureVisible(query);
      await t.enterText(query, 'BROad nasd');
      await t.pumpAndSettle();
      expect(find.text('전체 2종목 중 1종목'), findsOneWidget);
      expect(row(1), findsNothing);
      expect(row(0), findsOneWidget);
      expect(find.text('40.0%'), findsOneWidget);
      expect(find.textContaining('전체 주식 평가액 \$2,000.00'), findsOneWidget);
      await _pump(t, currency: DisplayCurrency.krw, rate: 1280);
      expect(row(1), findsNothing);
      expect(find.text('40.0%'), findsOneWidget);
      expect(find.text('평가액 ₩1,024,000'), findsOneWidget);
      expect(find.text('평가손익 -₩12,800 (-1.23%)'), findsOneWidget);
      expect(find.text('표시 환율 1 USD = ₩1280 기준 (키움)'), findsOneWidget);
      await t.enterText(query, '미등록');
      await t.pumpAndSettle();
      expect(find.text('일치하는 보유 종목이 없습니다.'), findsOneWidget);
      await _tap(t, find.text('목록 초기화'));
      expect(row(1), findsOneWidget);
      expect(t.getTopLeft(row(0)).dy, lessThan(t.getTopLeft(row(1)).dy));
      await t.enterText(query, '반도체');
      await t.pumpAndSettle();
      expect(row(0), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('page limit, search, sort and expiry reset on replacement', (
    t,
  ) async {
    final many = _list(
      List.generate(
        30,
        (i) => Position(
          symbol: 'ITEM$i',
          exchange: 'NYSE',
          qty: '1',
          orderableQty: '1',
          avgPrice: 9,
          evalUsd: 10,
          pnlUsd: 1,
        ),
      ),
      total: '300',
    );
    await _pump(t, balance: many);
    expect(row(14), findsOneWidget);
    expect(row(15), findsNothing);
    await _tap(t, find.text('보유 종목 더 보기 (15/30)'));
    expect(row(29), findsOneWidget);
    await _tap(t, find.text('종목순'));
    expect(row(29), findsNothing);
    await t.enterText(find.byKey(_search), 'item29');
    await t.pumpAndSettle();
    expect(row(29), findsOneWidget);
    await _pump(t);
    expect(t.widget<TextField>(find.byKey(_search)).controller!.text, isEmpty);
    expect(
      t
          .widget<ChoiceChip>(find.byKey(const ValueKey('holding-sort-broker')))
          .selected,
      isTrue,
    );
    expect(find.text('주문 가능 0주'), findsOneWidget);
    await _pump(t, current: false);
    expect(find.textContaining('이전 또는 일부 조회'), findsOneWidget);
    expect(find.textContaining('주문 가능'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('최대 비중'), findsNothing);
    expect(find.text('보유 30주'), findsOneWidget);
  });

  testWidgets('unknown and malformed data never looks like money or shares', (
    t,
  ) async {
    const invalid = Position(
      symbol: 'X',
      exchange: 'NYSE',
      qty: '2.5',
      orderableQty: '8',
      avgPrice: -2,
      evalUsd: double.nan,
      pnlUsd: double.infinity,
      currentPrice: -1,
    );
    const other = Position(
      symbol: 'Y',
      exchange: 'NYSE',
      qty: '4',
      currency: 'CAD',
      avgPrice: 300,
      evalUsd: 855,
      pnlUsd: 90,
    );
    await _pump(t, balance: _list([other, invalid, _second]));
    expect(find.textContaining('모든 보유 종목의 USD'), findsOneWidget);
    expect(find.text('통화 CAD · USD 금액 표시 보류'), findsOneWidget);
    expect(find.textContaining('855'), findsNothing);
    expect(find.text('주문 가능 확인 필요'), findsOneWidget);
    expect(find.text('보유 확인 필요'), findsOneWidget);
    expect(find.text('평가액 미확인'), findsOneWidget);
    expect(find.text('평균가 미확인'), findsOneWidget);
    expect(find.text('현재가 미확인'), findsOneWidget);
    expect(find.text('평가손익 미확인'), findsOneWidget);
    expect(find.textContaining('NaN'), findsNothing);
    expect(find.textContaining('Infinity'), findsNothing);
    await t.enterText(find.byKey(_search), 'BROAD');
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await _pump(t, balance: _list([_soxl, _soxl]));
    expect(find.textContaining('여러 번'), findsOneWidget);
    await _pump(t, balance: _list([invalid]));
    expect(find.textContaining('수량을 확인'), findsOneWidget);
    await _pump(t, balance: _list([_soxl], total: null));
    expect(find.textContaining('합계를 확인'), findsOneWidget);
    await _pump(t, balance: _list([_soxl]));
    expect(find.textContaining('일치하지 않습니다'), findsOneWidget);
    await _pump(t, balance: _list([]));
    expect(find.text('보유 종목 없음'), findsOneWidget);
    expect(find.byKey(_search), findsNothing);
  });

  test('invalid or absent rate never falls through to a global fallback', () {
    for (final rate in <double?>[null, 0, -1, double.infinity, double.nan]) {
      final money = AccountMoney(
        requested: DisplayCurrency.krw,
        broker: BrokerId.kis,
        snapshotRate: rate,
      );
      expect(money.currency, DisplayCurrency.usd);
      expect(money.format(123), r'$123.00');
    }
    final overflow = AccountMoney(
      requested: DisplayCurrency.krw,
      broker: BrokerId.kis,
      snapshotRate: double.maxFinite,
    );
    expect(overflow.format(2), '미확인');
  });

  testWidgets(
    'AccountTab binds conversion and holdings to a single snapshot, expiry and refresh',
    (t) async {
      _size(t);
      var now = _observed;
      AccountSnapshot statement(double? rate) => AccountSnapshot(
        environment: 'mock',
        scopeKey: mockScope.key,
        fetchedAt: now,
        balance: _balance,
        pendingOrders: const [],
        filledOrders: const [],
        displayUsdKrwRate: rate,
      );
      final next = Completer<AccountSnapshot?>();
      var reads = 0;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...accountIdentityFixture(clock: () => now),
            unknownOrderResolutionProvider.overrideWith((_) async {}),
            accountSnapshotProvider.overrideWith(
              (_) async => ++reads == 1 ? statement(1300) : next.future,
            ),
            accountSectionProvider.overrideWith((_) => AccountSection.holdings),
            displayCurrencyProvider.overrideWith((_) => DisplayCurrency.krw),
            usdKrwRateProvider.overrideWith(
              (_) => UsdKrwRateInfo(
                rate: 9999,
                source: 'unrelated',
                fetchedAt: now,
              ),
            ),
          ],
          child: const MaterialApp(home: Scaffold(body: AccountTab())),
        ),
      );
      await t.pumpAndSettle();
      final c = ProviderScope.containerOf(
        t.element(find.byType(AccountTab)),
        listen: false,
      );
      expect(find.text('평가액 ₩1,560,000'), findsOneWidget);
      expect(find.textContaining('9999'), findsNothing);
      expect(find.text('주문 가능 0주'), findsOneWidget);
      now = _observed.add(const Duration(minutes: 2));
      await t.pump(const Duration(minutes: 2));
      await t.pumpAndSettle();
      expect(find.textContaining('주문 가능'), findsNothing);
      expect(find.textContaining('이전 또는 일부 조회'), findsOneWidget);
      expect(find.textContaining('₩'), findsNothing);
      final waiting = c.refresh(accountSnapshotProvider);
      expect(waiting.isLoading && waiting.hasValue, isTrue);
      expect(c.read(accountReadProvider).status, AccountReadStatus.loading);
      await t.pump();
      expect(find.byType(HoldingsCard), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      next.complete(statement(null));
      await t.pumpAndSettle();
      expect(find.textContaining('환율 미확인'), findsOneWidget);
      expect(find.text(r'평가액 $1,200.00'), findsOneWidget);
      expect(find.textContaining('₩'), findsNothing);
      c.read(accountSectionProvider.notifier).state = AccountSection.summary;
      await t.pumpAndSettle();
      expect(find.text('총자산 (USD)'), findsOneWidget);
      expect(find.text(r'$9,500.00'), findsOneWidget);
      expect(find.textContaining('환율 미확인'), findsOneWidget);
      // RP is already denominated in KRW, independent of the USD rate.
      expect(find.text('₩3,200,000'), findsOneWidget);
      expect(find.textContaining('₩'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
