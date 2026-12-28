import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/halt_switch.dart';
import 'package:trade_bot/data/orders/order_execution_policy_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/dongpa/dongpa_sell_logic.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/nyse/nyse_calendar_store.dart';
import 'package:trade_bot/domain/orders/broker_reservation.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_execution_policy.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _NoHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Statement QA is offline');
}

class _StatementBroker extends Fake
    implements BrokerAccountRepository, BrokerReservationReader {
  bool connected = true;
  int tradeCalls = 0;
  @override
  BrokerId get brokerId => BrokerId.kis;
  // Exercise the real-account review with synthetic statements only.
  @override
  bool get isMock => false;
  @override
  String get accountNo => 'FIXTURE-4821';

  static const sale = FilledOrder(
    orderNo: 'QA-S3',
    symbol: 'SOXL',
    exchange: 'AMEX',
    side: 'sell',
    ordQty: '3',
    filledQty: '3',
    filledPrice: 45,
    orderTime: '154500',
    tradingDate: '20261002',
  );
  AccountBalance balance({required bool afterSale}) => AccountBalance(
    cashUsd: afterSale ? 424.88 : 290,
    totalEvalUsd: afterSale ? 405 : 540,
    unrealizedPnlUsd: 0,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'AMEX',
        qty: afterSale ? '9' : '12',
        avgPrice: 40,
        evalUsd: afterSale ? 405 : 540,
        pnlUsd: 0,
      ),
    ],
  );
  @override
  Future<AccountBalance> getBalance() async {
    if (!connected) throw const SocketException('injected offline statement');
    return balance(afterSale: true);
  }

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async => [
    if (fromDate.compareTo(sale.tradingDate!) <= 0 &&
        toDate.compareTo(sale.tradingDate!) >= 0)
      sale,
  ];
  @override
  Future<List<PendingOrder>> getPendingOrders() async => const [];
  @override
  Future<List<BrokerReservation>> getReservations({
    required String fromDate,
    required String toDate,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #submitOrder ||
        invocation.memberName == #cancelOrder) {
      tradeCalls++;
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _NoHttp();
  tz.initializeTimeZones();
  testWidgets(
    'actual holdings and cash survive a failed refresh, save and Android SQLite reopen',
    (t) async {
      final now = toEt(DateTime.utc(2026, 10, 5, 14));
      final account = OrderAccountScope(
        broker: BrokerId.kis,
        accountId: 'a' * 64,
        environment: 'live',
      );
      final broker = _StatementBroker();
      final path =
          '${await getDatabasesPath()}/qa-adjustment-${DateTime.now().microsecondsSinceEpoch}.db';
      var db = await AppDatabase.open(path: path);
      final halt = HaltSwitch(pathResolver: () async => '$path.halt');
      final container = ProviderContainer(
        overrides: [
          orderAccountScopeProvider.overrideWith((_) async => account),
          orderDatabaseOpenerProvider.overrideWithValue(() async => db),
          orderClockProvider.overrideWithValue(() => now),
          dongpaNowProvider.overrideWithValue(now),
          haltSwitchProvider.overrideWithValue(halt),
          activeBrokerRepositoryProvider.overrideWith((_) async => broker),
          kisConfigProvider.overrideWith((_) async => null),
          kiwoomConfigProvider.overrideWith((_) async => null),
          activeBrokerConfigStatusProvider.overrideWith(
            (_) async => const BrokerConfigStatus(
              brokerId: BrokerId.kis,
              isConfigured: true,
              environment: 'real',
              accountMask: '****4821',
            ),
          ),
          accountSnapshotProvider.overrideWith(
            (_) async => AccountSnapshot(
              environment: 'real',
              scopeKey: account.key,
              fetchedAt: now,
              balance: await broker.getBalance(),
              pendingOrders: const [],
              filledOrders: const [_StatementBroker.sale],
            ),
          ),
          dongpaEffectiveConfigProvider.overrideWith(
            (_) async => DongpaConfig.defaultConfig,
          ),
          dongpaPriceDataProvider.overrideWith((_) async {
            final dates = <String>[
              for (
                var d = DateTime.utc(2026);
                !d.isAfter(DateTime.utc(2026, 10, 2));
                d = d.add(const Duration(days: 1))
              )
                if (isTradingDay(d, NyseCalendarStore.holidays)) dateDash(d),
            ];
            return DongpaPriceData(
              prices: [for (final d in dates) (d, 40.0)],
              rsiPrices: [for (final (i, d) in dates.indexed) (d, 100.0 + i)],
              symbolPrices: const {},
              sourceVersion: dongpaMarketDataSourceVersion,
              fetchedAt: '2026-10-02T20:10:00Z',
            );
          }),
        ],
      );
      addTearDown(() async {
        container.dispose();
        if (db.isOpen) await db.close();
        await deleteDatabase(path);
        final sentinel = File('$path.halt');
        if (await sentinel.exists()) await sentinel.delete();
      });
      final store = container.read(dongpaOperatingStoreProvider);
      await container
          .read(brokerObservationStoreProvider)
          .save(
            BrokerObservation(
              fromDate: '20260929',
              toDate: '20261002',
              observedAt: now.subtract(const Duration(seconds: 1)),
              balance: broker.balance(afterSale: false),
              fills: const [],
              pending: const [],
              reservationsChecked: true,
            ),
          );
      await store.confirm(
        basis: await store.reviewBasis(),
        config: DongpaConfig.defaultConfig,
        costsAndAllocationConfirmed: true,
        terminalOrdersConfirmed: true,
        state: DongpaOperatingState(
          asOf: '20261002',
          capital: 500,
          cash: 90,
          completedDays: 2,
          season: 1,
          outsideQty: 2,
          note: '최초 매수 명세',
          lots: const [
            DongpaOperatingLot(
              id: 'original-lot',
              buyDate: '20261001',
              qty: 10,
              costBasis: 400.5,
              targetPrice: 45,
              stopDate: '20261012',
              evidence: '최초 매수 명세',
            ),
          ],
        ),
      );
      final openingId = (await store.latest())!.id;
      final policies = OrderExecutionPolicyStore(() async => db);
      final session = newExecutionSessionId();
      final policyId = await policies.approve(
        OrderExecutionPolicy(
          scope: account.key,
          configHash: operatingDigest(DongpaConfig.defaultConfig.toJson()),
          firstDate: '20261005',
          lastDate: '20261005',
          dailyBuyCents: 10000,
          maxQty: 3,
          dailyOrders: 2,
          approvedAt: now,
        ),
        session,
      );
      await policies.checkActive(account.key, policyId, session);

      Future<void> settle() async {
        await t.pump();
        await t.pumpAndSettle(
          const Duration(milliseconds: 80),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 10),
        );
      }

      Future<void> waitFor(Finder target) async {
        final deadline = DateTime.now().add(const Duration(seconds: 12));
        while (target.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(target, findsOneWidget);
      }

      Future<void> reveal(Finder target) async {
        await waitFor(target);
        await Scrollable.ensureVisible(t.element(target), alignment: .5);
        await settle();
      }

      Future<void> tap(Finder target) async {
        await reveal(target);
        expect(target.hitTestable(), findsOneWidget);
        await t.tap(target);
        await settle();
      }

      Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      Future<void> enter(String label, String text) async {
        final input = field(label);
        await reveal(input);
        await t.enterText(input, text);
        FocusManager.instance.primaryFocus?.unfocus();
        await settle();
      }

      Future<void> frame(String name, Finder subject) async {
        await reveal(subject);
        expect(t.takeException(), isNull);
        if (const bool.fromEnvironment('CAPTURE_OPERATING_UX')) {
          debugPrint('DONGPA_UX_FRAME $name');
          await t.runAsync(
            () => Future<void>.delayed(const Duration(seconds: 3)),
          );
        }
      }

      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark,
            debugShowCheckedModeBanner: false,
            home: const Scaffold(body: SafeArea(child: AccountTab())),
          ),
        ),
      );
      await tap(
        find.byKey(const ValueKey('account-section-tab-reconciliation')),
      );
      await tap(find.text('전략에서 실제 회차·잔액 조정'));
      final strategyList = find.byKey(
        const PageStorageKey('strategy-detail-orders'),
      );
      final scroll = find
          .descendant(of: strategyList, matching: find.byType(Scrollable))
          .first;
      final review = find.text('실제 회차·잔액 확인');
      await t.scrollUntilVisible(
        review,
        420,
        scrollable: scroll,
        maxScrolls: 60,
      );
      await tap(review);
      await waitFor(find.textContaining('실제 보유량보다 3주 많이 배정'));
      await tap(find.text('최근 증권사 SOXL 체결'));
      expect(find.textContaining('매도 누적 3주'), findsOneWidget);
      await tap(find.widgetWithText(OutlinedButton, '실제 보유로 회차 조정'));
      await waitFor(find.textContaining('10주 → 7주'));
      await tap(find.widgetWithText(ChoiceChip, '대금과 비용 입력'));
      await enter('잔여 매입대금 (USD)', '280');
      await enter('잔여 매수비용 (USD)', '0.35');
      await enter('명세·조정 사유', '부분 매도 정산 명세');
      await frame(
        '07-lot-review',
        find.textContaining('조정 후 잔여 취득원가  USD 280.35'),
      );
      final apply = find.widgetWithText(FilledButton, '입력에 반영');
      await tap(apply);
      await tap(find.widgetWithText(TextButton, '실제 예수금으로 현금 조정'));
      await enter('동파 외 현금 (USD)', '200');
      await enter('명세·조정 사유', '매도비용 차감 후 예수금');
      await frame(
        '08-cash-review',
        find.textContaining('조정 후 동파 현금  USD 224.88'),
      );
      await tap(apply);

      final refresh = find.widgetWithText(TextButton, '입력 유지하고 계좌 다시 대사');
      final save = find.widgetWithText(FilledButton, '확인 원장 저장');
      broker.connected = false;
      await tap(refresh);
      await waitFor(find.text('계좌 다시 대사를 완료한 뒤 저장하세요.'));
      Future<void> confirmInputs() async {
        for (var i = 0; i < 2; i++) {
          await tap(find.byType(CheckboxListTile).at(i));
        }
      }

      await confirmInputs();
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      expect((await store.latest())!.id, openingId);
      broker.connected = true;
      await tap(refresh);
      await waitFor(
        find.byWidgetPredicate(
          (widget) =>
              widget is TextButton &&
              widget.onPressed != null &&
              widget.child is Text &&
              (widget.child as Text).data == '입력 유지하고 계좌 다시 대사',
        ),
      );
      expect(
        t.widget<CheckboxListTile>(find.byType(CheckboxListTile).first).value,
        isFalse,
      );
      expect(
        t.widget<TextField>(field('동파 배정 현금 (USD)')).controller!.text,
        '224.88',
      );
      await confirmInputs();
      await tap(save);
      await waitFor(find.textContaining('실제 회차·잔액을 저장했습니다.'));
      final evidence = find.text('최근 원장 확인 근거');
      await tap(evidence);
      await waitFor(find.textContaining('7주 · 잔여원가 USD 280.35'));
      await tap(evidence);
      final sell = find.widgetWithText(
        OutlinedButton,
        'SOXL 매도 7주 · LOC \$45.00',
      );
      await frame('09-adjusted-plan', sell);
      expect(await halt.isTripped(), isTrue);
      expect(broker.tradeCalls, 0);
      await t.pumpWidget(const SizedBox.shrink());
      await settle();

      await db.close();
      db = await AppDatabase.open(path: path);
      final saved = (await readOperatingCheckpoint(db, account.key))!;
      expect(saved.id, isNot(openingId));
      final lot = saved.state.lots.single;
      expect(
        (lot.id, lot.qty, lot.costBasis, lot.targetPrice, lot.stopDate),
        ('original-lot', 7, 280.35, 45, '20261012'),
      );
      expect((saved.state.cash, saved.state.outsideQty), (224.88, 2));
      final plan = (await db.query(
        'dongpa_operating_plans',
        where: 'scope = ?',
        whereArgs: [account.key],
      )).single;
      expect(plan['checkpoint_id'], saved.id);
      final payload = jsonDecode(plan['payload'] as String) as Map;
      final storedSell = (payload['lines'] as List)
          .where((line) => line['side'] == 'sell')
          .single;
      expect(
        (payload['date'], storedSell['lotId'], storedSell['qty']),
        ('20261005', lot.id, 7),
      );
      expect(await db.query('dongpa_operating_checkpoints'), hasLength(2));
      expect(await db.query('actual_execution_events'), hasLength(1));
      expect(await db.query('order_execution_policies'), hasLength(1));
      for (final table in [
        'order_execution_policy_active',
        'order_journal',
        'order_cash_reservations',
      ]) {
        expect(await db.query(table), isEmpty, reason: table);
      }
    },
  );
}
