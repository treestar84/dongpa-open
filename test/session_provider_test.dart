import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

import 'support/fake_path_provider.dart';

DongpaState _state({double totalAssets = 10030}) {
  const mobileSummary = DongpaMobileSummary(
    season: 1,
    buyCount: 1,
    stopLossCount: 0,
    seasonRealizedPnl: 0,
    seasonRealizedBuyPnlRate: 0,
    seasonRealizedCapitalPnlRate: 0,
    unrealizedPnl: 30,
    unrealizedBuyPnlRate: 0.5,
    unrealizedCapitalPnlRate: 0.3,
  );
  return DongpaState(
    records: const [],
    prices: const [],
    currentMode: 'SF',
    currentCapital: 10000,
    totalRealizedPnl: 500,
    holdingQty: 10,
    cashBalance: 9000,
    totalAssets: totalAssets,
    boardSummary: const DongpaBoardSummary(
      assetPnlRate: 0.1,
      openPositionCount: 1,
      pendingPositionCount: 0,
      todayStopLossCount: 0,
      totalHoldQty: 10,
      totalBuyAmount: 420,
    ),
    mobileSummary: mobileSummary,
    mobileView: DongpaMobileView(
      asOfDate: '2026-06-09',
      previousTradingDate: '2026-06-08',
      season: 1,
      tradingDay: 1,
      holdingQty: 10,
      orderCards: const [],
      pendingPositions: const [],
      yesterdayFills: const [],
      seasonSummary: mobileSummary,
      cumulativeSummary: DongpaCumulativeSummary(
        totalRealizedPnl: 500,
        unrealizedPnl: 30,
        totalAssets: totalAssets,
        assetPnlRate: 0.1,
      ),
    ),
    orderLines: const [],
    mergedOrderLines: const [],
    weekModes: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tz.initializeTimeZones);

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('session_provider_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  // 2026-06-09(화)는 거래일, 09:00 ET(프리마켓 슬롯) — UTC 13:00.
  const tradingNowUtc = 13;

  test('휴장일(주말)에는 체크리스트가 비어 있다', () async {
    final container = ProviderContainer(
      overrides: [
        // 2026-06-13(토).
        orderClockProvider.overrideWithValue(
          () => DateTime.utc(2026, 6, 13, 14),
        ),
      ],
    );
    addTearDown(container.dispose);

    final items = await container.read(sessionChecklistProvider.future);
    expect(items, isEmpty);
  });

  test('거래일에는 7개 항목이 미완료로 시작한다', () async {
    final container = ProviderContainer(
      overrides: [
        orderClockProvider.overrideWithValue(
          () => DateTime.utc(2026, 6, 9, tradingNowUtc),
        ),
      ],
    );
    addTearDown(container.dispose);

    final items = await container.read(sessionChecklistProvider.future);
    expect(items, hasLength(7));
    expect(items.every((item) => !item.done), isTrue);
  });

  test('toggleSessionChecklistItem으로 체크하면 재조회에도 유지된다', () async {
    final container = ProviderContainer(
      overrides: [
        orderClockProvider.overrideWithValue(
          () => DateTime.utc(2026, 6, 9, tradingNowUtc),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(sessionChecklistProvider.future);
    await container
        .read(sessionChecklistStoreProvider)
        .setDone('2026-06-09', 'data_freshness_check', true);
    container.invalidate(sessionChecklistProvider);

    final items = await container.read(sessionChecklistProvider.future);
    final item = items.firstWhere((i) => i.id == 'data_freshness_check');
    expect(item.done, isTrue);
  });

  test(
    'sessionPerformanceAutoRecordProvider가 오늘 스냅샷을 기록하면 성과 스냅샷 항목이 자동완료된다',
    () async {
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 6, 9, tradingNowUtc),
          ),
          dongpaStateProvider.overrideWith((ref) async => _state()),
        ],
      );
      addTearDown(container.dispose);

      await container.read(sessionPerformanceAutoRecordProvider.future);
      container.invalidate(sessionChecklistProvider);

      final items = await container.read(sessionChecklistProvider.future);
      final snapshotItem = items.firstWhere(
        (i) => i.id == 'performance_snapshot',
      );
      expect(snapshotItem.done, isTrue);

      final store = container.read(dailyPerformanceStoreProvider);
      final entries = await store.loadAll();
      expect(entries, hasLength(1));
      expect(entries.single.date, '2026-06-09');
      expect(entries.single.totalAssets, _state().totalAssets);
      expect(
        entries.single.unrealizedPnl,
        _state().mobileSummary.unrealizedPnl,
      );
    },
  );

  test(
    'sessionPerformanceAutoRecordProvider를 여러 번 호출해도 같은 날짜는 한 건만 남는다(멱등)',
    () async {
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 6, 9, tradingNowUtc),
          ),
          dongpaStateProvider.overrideWith((ref) async => _state()),
        ],
      );
      addTearDown(container.dispose);

      await container.read(sessionPerformanceAutoRecordProvider.future);
      container.invalidate(sessionPerformanceAutoRecordProvider);
      await container.read(sessionPerformanceAutoRecordProvider.future);

      final store = container.read(dailyPerformanceStoreProvider);
      final entries = await store.loadAll();
      expect(entries, hasLength(1));
    },
  );
}
