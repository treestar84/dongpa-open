import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/bondsgov/bond_sgov_store.dart';
import 'package:trade_bot/data/persistence/json_store.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_config.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';

import 'support/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bond_sgov_store_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('config 라운드트립 — 없으면 defaultConfig', () async {
    const store = BondSgovStore();
    final loaded = await store.loadConfig();
    expect(loaded.symbol, 'SGOV');
    expect(loaded.cashBufferRate, 0.02);
    expect(loaded.bandShares, 1);

    const custom = BondSgovConfig(
      symbol: 'SGOV',
      cashBufferRate: 0.05,
      bandShares: 2,
    );
    await store.saveConfig(custom);
    final reloaded = await store.loadConfig();
    expect(reloaded.cashBufferRate, 0.05);
    expect(reloaded.bandShares, 2);
  });

  test('원장 append-only — 순서를 보존한다', () async {
    const store = BondSgovStore();
    await store.appendLedger(
      const BondSgovLedgerEntry(
        date: '2026-07-01',
        type: BondSgovLedgerEntryType.buy,
        qty: 10,
        price: 100.0,
        amount: 1000.0,
      ),
    );
    await store.appendLedger(
      const BondSgovLedgerEntry(
        date: '2026-07-08',
        type: BondSgovLedgerEntryType.sell,
        qty: -3,
        price: 101.0,
        amount: 303.0,
      ),
    );

    final ledger = await store.loadLedger();
    expect(ledger, hasLength(2));
    expect(ledger[0].date, '2026-07-01');
    expect(ledger[1].date, '2026-07-08');
    expect(ledger[1].type, BondSgovLedgerEntryType.sell);
  });

  test('동시 append는 모든 레코드를 유실 없이 보존한다', () async {
    const store = BondSgovStore();

    await Future.wait([
      for (var i = 0; i < 10; i++)
        store.appendLedger(
          BondSgovLedgerEntry(
            date: '2026-07-${(1 + i).toString().padLeft(2, '0')}',
            type: BondSgovLedgerEntryType.dividend,
            qty: 0,
            price: 0,
            amount: i.toDouble(),
            note: 'div-$i',
          ),
        ),
    ]);

    final ledger = await store.loadLedger();
    expect(ledger, hasLength(10));
    expect(ledger.map((e) => e.note).toSet(), {
      for (var i = 0; i < 10; i++) 'div-$i',
    });
  });

  test('배당 리마인더 상태 라운드트립 — 없으면 null', () async {
    const store = BondSgovStore();
    final initial = await store.loadDividendReminderState();
    expect(initial.lastNotifiedMonth, isNull);

    await store.saveDividendReminderState(
      const BondSgovDividendReminderState(lastNotifiedMonth: '2026-07'),
    );
    final reloaded = await store.loadDividendReminderState();
    expect(reloaded.lastNotifiedMonth, '2026-07');
  });

  test('가격 캐시 — 날짜 오름차순 정렬 및 중복 제거', () async {
    const store = BondSgovStore();
    await store.savePriceCache([
      ('2026-07-02', 100.5),
      ('2026-07-01', 100.0),
      ('2026-07-01', 100.1), // 중복 날짜 — 마지막 값이 남아야 함
    ]);

    final cache = await store.loadPriceCache();
    expect(cache, [('2026-07-01', 100.1), ('2026-07-02', 100.5)]);
  });

  test('가격 캐시 — 손상된 0.0/음수/비유한 종가 행은 걸러낸다', () async {
    const store = BondSgovStore();
    final path = await AppPaths.bondSgovPriceCacheFile();
    await JsonStore.write(path, [
      {'date': '2026-07-01', 'close': 100.0},
      {'date': '2026-07-02', 'close': 0.0}, // 손상 — 중간 행이 0으로 유통되면 안 됨
      {'date': '2026-07-03', 'close': -1.0},
      {'date': '2026-07-04'}, // close 필드 누락
      {'date': '2026-07-05', 'close': 101.0},
    ]);

    final cache = await store.loadPriceCache();
    expect(cache, [('2026-07-01', 100.0), ('2026-07-05', 101.0)]);
  });

  test('브로커 스코프가 다르면 별도 파일에 저장된다', () async {
    const kisStore = BondSgovStore(brokerScope: 'kis');
    const kiwoomStore = BondSgovStore(brokerScope: 'kiwoom');

    await kisStore.saveConfig(
      const BondSgovConfig(cashBufferRate: 0.01, bandShares: 1),
    );
    await kiwoomStore.saveConfig(
      const BondSgovConfig(cashBufferRate: 0.09, bandShares: 3),
    );

    expect((await kisStore.loadConfig()).cashBufferRate, 0.01);
    expect((await kiwoomStore.loadConfig()).cashBufferRate, 0.09);
  });
}
