import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/core/trading_date.dart';
import 'package:trade_bot/data/dongpa/dongpa_market_data.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';
import 'package:trade_bot/providers/today_approval_provider.dart';

void main() {
  sqfliteFfiInit();
  tzdata.initializeTimeZones();
  late Directory dir;
  late Database db;
  late DongpaOperatingStore store;
  final now = DateTime.utc(2026, 10, 5, 14);
  final config = DongpaConfig.defaultConfig;
  final account = OrderAccountScope(
    broker: BrokerId.kis,
    accountId: 'a' * 64,
    environment: 'live',
  );
  final dates = [
    for (
      var date = DateTime(2026, 1, 1);
      !date.isAfter(DateTime(2026, 10, 2));
      date = shiftCivilDate(date, 1)
    )
      if (date.weekday <= 5) dateDash(date),
  ];
  DongpaPriceData data({String? fetchedAt}) => DongpaPriceData(
    symbolPrices: const {},
    prices: [for (final d in dates) (d, 40)],
    rsiPrices: [
      for (var i = 0; i < dates.length; i++) (dates[i], 100 + i.toDouble()),
    ],
    sourceVersion: dongpaMarketDataSourceVersion,
    fetchedAt: fetchedAt ?? '2026-10-02T20:10:00Z',
  );
  ProviderContainer container(DongpaPriceData prices) => ProviderContainer(
    overrides: [
      dongpaOperatingStoreProvider.overrideWithValue(store),
      dongpaEffectiveConfigProvider.overrideWith((ref) async => config),
      dongpaPriceDataProvider.overrideWith((ref) async => prices),
    ],
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('dongpa-operating-provider');
    db = await AppDatabase.open(
      path: '${dir.path}/db',
      factory: databaseFactoryFfi,
    );
    store = DongpaOperatingStore(
      scope: () async => account,
      database: () async => db,
      clock: () => now,
    );
    final observations = BrokerObservationStore(
      scope: () async => account,
      database: () async => db,
    );
    await observations.save(
      BrokerObservation(
        fromDate: '20261001',
        toDate: '20261005',
        observedAt: now,
        balance: const AccountBalance(
          cashUsd: 1000,
          totalEvalUsd: 0,
          unrealizedPnlUsd: 0,
          positions: [],
        ),
        fills: [],
        pending: [],
      ),
    );
    await store.confirm(
      basis: await store.reviewBasis(),
      state: DongpaOperatingState(
        asOf: '20261002',
        capital: 13000,
        cash: 90,
        completedDays: 3,
        season: 1,
        outsideQty: 0,
        lots: [],
        note: '실계좌 확인',
      ),
      config: config,
      costsAndAllocationConfirmed: true,
      terminalOrdersConfirmed: true,
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'real price and RSI inputs produce the next Monday plan from actual cash',
    () async {
      final c = container(data());
      addTearDown(c.dispose);
      final preview = await c.read(dongpaOperatingPreviewProvider.future);
      expect(preview!.tradingDate, '20261005');
      expect(preview.previousClose, 40);
      expect(preview.lines.single.qty, 2);
      for (final table in [
        'dongpa_operating_plans',
        'dongpa_plan_archive',
        'order_approvals',
        'dongpa_operating_order_links',
        'order_cash_reservations',
      ]) {
        expect(await db.query(table), isEmpty, reason: table);
      }
      final plan = await c.read(dongpaOperatingPlanProvider.future);
      expect(plan!.checkpoint.id, preview.checkpoint.id);
      expect(plan.lines.single.toJson(), preview.lines.single.toJson());
      expect(plan.tradingDate, '20261005');
      expect(plan.lines.single.qty, 2);
      expect(plan.lines.single.price, 42);
      expect(plan.checkpoint.state.cash, 90);
      expect((await db.query('dongpa_operating_plans')).length, 1);
    },
  );
  test('같은 가격·수량의 매도라도 매수일과 주문 방식이 일치한 실제 회차만 선택한다', () async {
    final point = (await store.latest())!;
    final view = DongpaOperatingPlanView(point, '20261005', const [
      DongpaOperatingLine(
        id: 'sell:20261001',
        side: 'sell',
        qty: 2,
        price: 43,
        method: 'LOC',
      ),
      DongpaOperatingLine(
        id: 'sell:20261002',
        side: 'sell',
        qty: 2,
        price: 43,
        method: 'LOC',
      ),
      DongpaOperatingLine(
        id: 'sell:20260929',
        side: 'sell',
        qty: 2,
        price: 0,
        method: 'MOC',
      ),
    ], 40);
    DongpaOrderLine candidate(
      String date, {
      String type = 'SELL_LOC',
      double price = 43,
    }) => DongpaOrderLine(
      orderType: type,
      qty: 2,
      price: price,
      sourceDate: date,
    );
    expect(
      matchingOperatingLine(view, candidate('2026-10-01'), 2),
      'sell:20261001',
    );
    expect(
      matchingOperatingLine(view, candidate('2026-10-02'), 2),
      'sell:20261002',
    );
    expect(matchingOperatingLine(view, candidate('2026-09-30'), 2), isNull);
    expect(matchingOperatingLine(view, candidate('2026-10-02'), 1), isNull);
    expect(
      matchingOperatingLine(view, candidate('2026-10-02', price: 43.01), 2),
      isNull,
    );
    expect(
      matchingOperatingLine(view, candidate('2026-10-02', type: 'SELL_MOC'), 2),
      isNull,
    );
    expect(
      matchingOperatingLine(view, candidate('2026-09-29', type: 'SELL_MOC'), 2),
      'sell:20260929',
    );
  });

  test(
    'intraday provisional close cannot become a next-day live plan',
    () async {
      final c = container(data(fetchedAt: '2026-10-02T19:59:00Z'));
      addTearDown(c.dispose);
      await expectLater(
        c.read(dongpaOperatingPreviewProvider.future),
        throwsA(isA<BusinessError>()),
      );
      await expectLater(
        c.read(dongpaOperatingPlanProvider.future),
        throwsA(isA<BusinessError>()),
      );
      expect(await db.query('dongpa_operating_plans'), isEmpty);
    },
  );
}
