import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/data/orders/session_checklist_store.dart';
import 'package:trade_bot/data/performance/daily_performance_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/domain/performance/session_performance.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

import 'support/fake_path_provider.dart';

DongpaState _state({
  double totalAssets = 10030,
  String? priceDate = '2026-06-08',
  String asOfDate = '2026-06-09',
  double cashBalance = 9000,
  int holdingQty = 10,
  double realized = 500,
}) {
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
    lastPriceDate: priceDate,
    totalRealizedPnl: realized,
    holdingQty: holdingQty,
    cashBalance: cashBalance,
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
      asOfDate: asOfDate,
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

class _RecordingStore extends DailyPerformanceStore {
  int writes = 0;
  bool reject = false;
  Completer<void>? barrier;
  final entered = Completer<void>();
  final finished = Completer<void>();

  @override
  Future<DailyPerformance?> recordSession(
    DailyPerformance entry, {
    required bool Function() stillCurrent,
  }) async {
    writes++;
    if (!entered.isCompleted) entered.complete();
    try {
      await barrier?.future;
      if (reject) throw StateError('synthetic write failure');
      return await super.recordSession(entry, stillCurrent: stillCurrent);
    } finally {
      if (!finished.isCompleted) finished.complete();
    }
  }
}

class _Checklist extends SessionChecklistStore {
  int marks = 0;
  final entered = Completer<void>();
  Completer<void>? barrier;
  bool reject = false;
  @override
  Future<void> markPerformance(
    String tradingDate, {
    required bool Function() stillCurrent,
  }) async {
    marks++;
    if (!entered.isCompleted) entered.complete();
    await barrier?.future;
    if (reject) throw StateError('synthetic mark failure');
    return super.markPerformance(tradingDate, stillCurrent: stillCurrent);
  }
}

ProviderContainer _recording(
  _RecordingStore store,
  _Checklist checklist, {
  DateTime Function()? clock,
  DongpaState Function()? state,
}) {
  final container = ProviderContainer(
    overrides: [
      orderClockProvider.overrideWithValue(
        clock ?? () => DateTime.utc(2026, 6, 9, 13),
      ),
      dailyPerformanceStoreProvider.overrideWithValue(store),
      sessionChecklistStoreProvider.overrideWithValue(checklist),
      sessionIdentityProvider.overrideWith(
        (_) async => (broker: BrokerId.kis, accountKey: 'scope'),
      ),
      dongpaStateProvider.overrideWith((_) async => state?.call() ?? _state()),
    ],
  );
  container.listen(sessionPerformanceAutoRecordProvider, (_, _) {});
  return container;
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

  test(
    'resolved account and broker generations do not share pending writes or completed items',
    () async {
      final current = StateProvider<String?>((_) => 'first');
      final container = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 6, 9, 13),
          ),
          confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
          orderAccountScopeProvider.overrideWith((ref) async {
            final id = ref.watch(current);
            if (id == null) return null;
            return OrderAccountScope(
              broker: BrokerId.kis,
              accountId: id,
              environment: 'live',
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      final listener = container.listen(sessionChecklistProvider, (_, _) {});
      addTearDown(listener.close);
      await container.read(sessionChecklistProvider.future);
      final first = container.read(sessionChecklistStoreProvider);
      await first.setDone('2026-06-09', 'data_freshness_check', true);
      container.read(current.notifier).state = 'second';
      final second = await container.read(sessionChecklistProvider.future);
      expect(second.any((item) => item.done), isFalse);
      await expectLater(
        first.setDone('2026-06-09', 'order_candidate_check', true),
        throwsStateError,
      );
      await container
          .read(sessionChecklistStoreProvider)
          .setDone('2026-06-09', 'order_candidate_check', true);
      container.read(current.notifier).state = null;
      expect(
        (await container.read(
          sessionChecklistProvider.future,
        )).any((item) => item.done),
        isFalse,
      );
      container.read(current.notifier).state = 'first';
      final reloaded = await container.read(sessionChecklistProvider.future);
      expect(reloaded.where((i) => i.done).map((i) => i.id), [
        'data_freshness_check',
      ]);
    },
  );

  test(
    'a mismatched or failed scope never falls back to the offline key',
    () async {
      for (final fail in [true, false]) {
        final container = ProviderContainer(
          overrides: [
            orderClockProvider.overrideWithValue(
              () => DateTime.utc(2026, 6, 9, 13),
            ),
            confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
            orderAccountScopeProvider.overrideWith((_) async {
              if (fail) throw StateError('scope not readable');
              return const OrderAccountScope(
                broker: BrokerId.kiwoom,
                accountId: 'other',
                environment: 'live',
              );
            }),
          ],
        );
        addTearDown(container.dispose);
        await expectLater(
          container.read(sessionChecklistProvider.future),
          throwsA(isA<Object>()),
        );
        final store = container.read(sessionChecklistStoreProvider);
        await expectLater(
          store.setDone('2026-06-09', 'wrong', true),
          throwsA(isA<Object>()),
        );
        expect(tempDir.listSync(recursive: true).whereType<File>(), isEmpty);
      }
    },
  );

  test('수동으로 체크하면 재조회에도 유지된다', () async {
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

      final checklist = container.listen(sessionChecklistProvider, (_, _) {});
      addTearDown(checklist.close);
      expect(
        (await container.read(
          sessionChecklistProvider.future,
        )).any((i) => i.done),
        isFalse,
      );
      final history = container.listen(
        dailyPerformanceHistoryProvider,
        (_, _) {},
      );
      addTearDown(history.close);
      expect(
        await container.read(dailyPerformanceHistoryProvider.future),
        isEmpty,
      );
      final watching = container.listen(
        sessionPerformanceAutoRecordProvider,
        (_, _) {},
      );
      addTearDown(watching.close);
      final result = await container.read(
        sessionPerformanceAutoRecordProvider.future,
      );
      expect(
        result?.status,
        PerformanceStatus.saved,
        reason: result?.reason.toString(),
      );
      expect(result?.entry?.priceDate, '2026-06-08');
      expect(result?.entry?.phase, PerformancePhase.beforeClose);
      final series = await container.read(
        dailyPerformanceHistoryProvider.future,
      );
      expect(series.single.date, '2026-06-09');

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

      final watching = container.listen(
        sessionPerformanceAutoRecordProvider,
        (_, _) {},
      );
      addTearDown(watching.close);
      await container.read(sessionPerformanceAutoRecordProvider.future);
      container.invalidate(sessionPerformanceWriteProvider);
      await container.read(sessionPerformanceAutoRecordProvider.future);

      final store = container.read(dailyPerformanceStoreProvider);
      final entries = await store.loadAll();
      expect(entries, hasLength(1));
    },
  );
  test(
    'basis distinguishes early close, ordinary close and calendar boundaries',
    () {
      final before = performanceBasis(DateTime(2026, 11, 27, 12, 59, 59));
      expect(before?.priceDate, '2026-11-25');
      expect(before?.phase, PerformancePhase.beforeClose);
      final after = performanceBasis(DateTime(2026, 11, 27, 13));
      expect(after?.priceDate, '2026-11-27');
      expect(after?.phase, PerformancePhase.afterClose);
      expect(
        performanceBasis(DateTime(2026, 6, 9, 15, 59, 59))?.priceDate,
        '2026-06-08',
      );
      expect(
        performanceBasis(DateTime(2026, 6, 9, 16))?.priceDate,
        '2026-06-09',
      );
      expect(performanceBasis(DateTime(2024, 1, 2, 9)), isNull);
      expect(
        performanceBasis(DateTime(2024, 1, 2, 16))?.priceDate,
        '2024-01-02',
      );
      expect(performanceBasis(DateTime(2029, 1, 2, 9)), isNull);
      expect(performanceBasis(toEt(DateTime.utc(2026, 12, 28, 1))), isNull);
      expect(
        performanceBasis(toEt(DateTime.utc(2026, 6, 12, 23)))?.priceDate,
        '2026-06-12',
      );
    },
  );

  test(
    'only the exact calculation day, price basis and bounded finite amounts are eligible',
    () {
      final basis = performanceBasis(DateTime(2026, 6, 9, 10));
      for (final price in [
        null,
        '2026-06-05',
        '2026-06-09',
        '2026-06-10',
        '20260608',
      ]) {
        expect(
          assessPerformance(_state(priceDate: price), basis).hold,
          PerformanceHold.price,
        );
      }
      expect(assessPerformance(_state(), null).hold, PerformanceHold.calendar);
      expect(
        assessPerformance(_state(asOfDate: '2026-06-08'), basis).hold,
        PerformanceHold.calculation,
      );
      expect(
        assessPerformance(
          _state(),
          performanceBasis(DateTime(2026, 6, 9, 16)),
        ).hold,
        PerformanceHold.price,
      );
      for (final state in [
        _state(totalAssets: 0),
        _state(totalAssets: -1),
        _state(totalAssets: double.nan),
        _state(cashBalance: double.infinity),
        _state(cashBalance: -1),
        _state(holdingQty: -1),
        _state(realized: double.negativeInfinity),
      ]) {
        expect(assessPerformance(state, basis).hold, PerformanceHold.figures);
      }
      final valid = assessPerformance(
        _state(holdingQty: 0, cashBalance: 0, realized: -1),
        basis,
      );
      expect(valid.entry?.realizedPnlToDate, -1);
    },
  );

  test(
    'weekend, closed markets and uncovered dates never touch either file',
    () async {
      for (final now in [
        DateTime.utc(2026, 6, 13, 14),
        DateTime.utc(2026, 12, 25, 15),
        DateTime.utc(2029, 1, 2, 15),
      ]) {
        final store = _RecordingStore(), checklist = _Checklist();
        final container = _recording(store, checklist, clock: () => now);
        final result = await container.read(
          sessionPerformanceAutoRecordProvider.future,
        );
        expect(result, isNull);
        expect(store.writes, 0);
        expect(checklist.marks, 0);
        container.dispose();
      }
      expect(tempDir.listSync(recursive: true).whereType<File>(), isEmpty);
    },
  );

  test(
    'save failure skips checklist and only succeeds after a fresh write',
    () async {
      final store = _RecordingStore()..reject = true;
      final checklist = _Checklist();
      final c = _recording(store, checklist);
      addTearDown(c.dispose);
      expect(
        (await c.read(sessionPerformanceAutoRecordProvider.future))?.status,
        PerformanceStatus.saveFailed,
      );
      expect(checklist.marks, 0);
      store.reject = false;
      c.invalidate(sessionPerformanceWriteProvider);
      expect(
        (await c.read(sessionPerformanceAutoRecordProvider.future))?.status,
        PerformanceStatus.saved,
      );
      expect(store.writes, 2);
      expect(checklist.marks, 1);
    },
  );

  test(
    'failed mark retries only that step with matching durable proof',
    () async {
      final store = _RecordingStore(), checklist = _Checklist()..reject = true;
      final c = _recording(store, checklist);
      addTearDown(c.dispose);
      expect(
        (await c.read(sessionPerformanceAutoRecordProvider.future))?.status,
        PerformanceStatus.checklistFailed,
      );
      expect(await checklist.loadDone('2026-06-09'), isEmpty);
      expect((await store.loadAll()).single.priceDate, '2026-06-08');
      checklist.reject = false;
      c.invalidate(sessionPerformanceAutoRecordProvider);
      expect(
        (await c.read(sessionPerformanceAutoRecordProvider.future))?.status,
        PerformanceStatus.saved,
      );
      expect(store.writes, 1);
      expect(checklist.marks, 2);
      expect(await checklist.loadDone('2026-06-09'), {'performance_snapshot'});
    },
  );

  test('changed stored evidence blocks a pending mark retry', () async {
    final store = _RecordingStore(), checklist = _Checklist()..reject = true;
    final c = _recording(store, checklist);
    addTearDown(c.dispose);
    final partial = await c.read(sessionPerformanceAutoRecordProvider.future);
    expect(partial?.status, PerformanceStatus.checklistFailed);
    await store.upsert(partial!.entry!.copyWith(totalAssets: 777));
    checklist.reject = false;
    c.invalidate(sessionPerformanceAutoRecordProvider);
    expect(
      (await c.read(sessionPerformanceAutoRecordProvider.future))?.reason,
      PerformanceHold.sessionChanged,
    );
    expect(store.writes, 1);
    expect(checklist.marks, 1);
    expect(await checklist.loadDone('2026-06-09'), isEmpty);
  });

  test('same-day presentation ticks never replay either stage', () async {
    var now = DateTime.utc(2026, 6, 9, 13);
    final store = _RecordingStore(), checklist = _Checklist();
    var runs = 0;
    final c = _recording(
      store,
      checklist,
      clock: () => now,
      state: () {
        runs++;
        return _state();
      },
    );
    addTearDown(c.dispose);
    await c.read(sessionPerformanceAutoRecordProvider.future);
    for (var i = 0; i < 60; i++) {
      now = now.add(const Duration(minutes: 1));
      c.invalidate(sessionNowEtProvider);
      await c.pump();
      await c.read(sessionPerformanceAutoRecordProvider.future);
    }
    expect([store.writes, checklist.marks, runs], [1, 1, 1]);
  });

  for (final (boundary, date, price) in [
    (DateTime.utc(2026, 6, 9, 20), '2026-06-09', '2026-06-08'),
    (DateTime.utc(2026, 11, 27, 18), '2026-11-27', '2026-11-25'),
    (DateTime.utc(2026, 6, 10, 4), '2026-06-09', '2026-06-09'),
  ]) {
    test(
      'a failed record write crossing $boundary discards the old price basis',
      () async {
        var now = boundary.subtract(const Duration(seconds: 1));
        final store = _RecordingStore()
          ..reject = true
          ..barrier = Completer();
        final checklist = _Checklist();
        final c = _recording(
          store,
          checklist,
          clock: () => now,
          state: () => _state(asOfDate: date, priceDate: price),
        );
        addTearDown(c.dispose);
        await store.entered.future;
        now = boundary;
        store.barrier!.complete();
        final result = await c.read(
          sessionPerformanceAutoRecordProvider.future,
        );
        expect(result?.reason, PerformanceHold.sessionChanged);
        expect(result?.status, PerformanceStatus.deferred);
        expect(await store.loadAll(), isEmpty);
        expect(checklist.marks, 0);
      },
    );

    test(
      'a blocked checkmark crossing $boundary re-evaluates the record',
      () async {
        var now = boundary.subtract(const Duration(seconds: 1));
        final store = _RecordingStore();
        final checklist = _Checklist()..barrier = Completer();
        final c = _recording(
          store,
          checklist,
          clock: () => now,
          state: () => _state(asOfDate: date, priceDate: price),
        );
        addTearDown(c.dispose);
        await checklist.entered.future;
        now = boundary;
        checklist.barrier!.complete();
        final result = await c.read(
          sessionPerformanceAutoRecordProvider.future,
        );
        expect(await checklist.loadDone(date), isEmpty);
        expect((await store.loadAll()).single.priceDate, price);
        expect(result?.reason, PerformanceHold.sessionChanged);
        expect(result?.status, PerformanceStatus.deferred);
      },
    );
  }

  for (final transition in ['close', 'new day', 'dispose']) {
    test('a delayed commit is discarded on $transition', () async {
      var now = DateTime.utc(2026, 6, 9, 19, 59, 59);
      final store = _RecordingStore()..barrier = Completer();
      final checklist = _Checklist();
      final container = _recording(store, checklist, clock: () => now);
      await store.entered.future;
      if (transition == 'dispose') {
        container.dispose();
      } else {
        now = transition == 'close'
            ? DateTime.utc(2026, 6, 9, 20)
            : DateTime.utc(2026, 6, 10, 4);
      }
      store.barrier!.complete();
      await store.finished.future;
      if (transition != 'dispose') {
        final result = await container.read(
          sessionPerformanceAutoRecordProvider.future,
        );
        expect(result?.reason, PerformanceHold.sessionChanged);
        container.dispose();
      }
      expect(await store.loadAll(), isEmpty);
      expect(checklist.marks, 0);
    });
  }

  test(
    'a switched account cancels an in-flight record without marking either scope',
    () async {
      final current = StateProvider<String>((_) => 'A');
      final store = _RecordingStore()..barrier = Completer();
      final c = ProviderContainer(
        overrides: [
          orderClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 6, 9, 13),
          ),
          dailyPerformanceStoreProvider.overrideWithValue(store),
          sessionIdentityProvider.overrideWith(
            (ref) async =>
                (broker: BrokerId.kis, accountKey: ref.watch(current)),
          ),
          dongpaStateProvider.overrideWith(
            (ref) async => _state(
              priceDate: ref.watch(current) == 'A' ? '2026-06-08' : null,
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      c.listen(sessionPerformanceAutoRecordProvider, (_, _) {});
      await store.entered.future;
      c.read(current.notifier).state = 'B';
      await c.pump();
      store.barrier!.complete();
      await store.finished.future;
      expect(
        (await c.read(sessionPerformanceAutoRecordProvider.future))?.reason,
        PerformanceHold.price,
      );
      expect(await store.loadAll(), isEmpty);
      expect(tempDir.listSync(recursive: true).whereType<File>(), isEmpty);
    },
  );
}
