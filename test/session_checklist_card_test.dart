import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/data/orders/session_checklist_store.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/presentation/today/session_checklist_card.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

class _Memory extends SessionChecklistStore {
  _Memory({this.identity});
  final Future<String?> Function()? identity;
  final byDay = <String, Set<String>>{};
  int reads = 0, writes = 0;
  bool rejectRead = false, rejectWrite = false;
  Completer<void>? readBarrier, writeBarrier;

  @override
  Future<Set<String>> loadDone(String tradingDate) async {
    await identity?.call();
    reads++;
    await readBarrier?.future;
    if (rejectRead) throw StateError('secret-file-contents');
    return {...?byDay[tradingDate]};
  }

  @override
  Future<void> setDone(String tradingDate, String itemId, bool done) async {
    writes++;
    await writeBarrier?.future;
    if (rejectWrite) throw StateError('secret-file-contents');
    final items = byDay.putIfAbsent(tradingDate, () => {});
    if (done) {
      items.add(itemId);
    } else {
      items.remove(itemId);
    }
  }
}

const _date = '2026-06-09';
const _item = 'refresh_balance_position';
final _box = find.descendant(
  of: find.byKey(const ValueKey('today-session-checklist-item-$_item')),
  matching: find.byType(Checkbox),
);

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Memory store, {
  DateTime Function()? clock,
  double font = 1,
}) async {
  final container = ProviderContainer(
    overrides: [
      orderClockProvider.overrideWithValue(
        clock ?? () => DateTime.utc(2026, 6, 9, 13),
      ),
      sessionChecklistStoreProvider.overrideWithValue(store),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(font)),
            child: const SingleChildScrollView(child: SessionChecklistCard()),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  setUpAll(zones.initializeTimeZones);

  testWidgets(
    'a rejected account lookup is resolved before reading any checkmarks',
    (tester) async {
      var lookups = 0;
      final stores = <_Memory>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            orderClockProvider.overrideWithValue(
              () => DateTime.utc(2026, 6, 9, 13),
            ),
            sessionIdentityProvider.overrideWith((_) async {
              if (++lookups == 1) {
                throw StateError('unavailable scoped identity');
              }
              return (broker: BrokerId.kis, accountKey: 'test-account');
            }),
            sessionChecklistStoreProvider.overrideWith((ref) {
              final identity = ref.watch(sessionIdentityProvider.future);
              final store = _Memory(
                identity: () async => (await identity).accountKey,
              );
              stores.add(store);
              return store;
            }),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: SessionChecklistCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('unavailable scoped identity'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(stores.single.reads, 0);
      await tester.tap(find.text('점검 다시 읽기'));
      await tester.pumpAndSettle();
      expect(lookups, 2);
      expect(stores.last.reads, 1);
      expect(find.text('0 / 7 완료'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'read failure, retry and write failure do not check an item optimistically',
    (tester) async {
      final store = _Memory()..rejectRead = true;
      await _mount(tester, store);
      expect(find.textContaining('secret-file'), findsNothing);
      expect(find.textContaining('읽지 못했습니다'), findsOneWidget);
      store.rejectRead = false;
      await tester.tap(find.text('점검 다시 읽기'));
      await tester.pumpAndSettle();
      expect(find.text('0 / 7 완료'), findsOneWidget);
      store.rejectWrite = true;
      await tester.tap(_box);
      await tester.pumpAndSettle();
      expect(find.textContaining('secret-file'), findsNothing);
      expect(tester.widget<Checkbox>(_box).value, isFalse);
      expect(find.text('저장 다시 시도'), findsOneWidget);
      store.rejectWrite = false;
      await tester.tap(find.text('저장 다시 시도'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 7 완료'), findsOneWidget);
      expect(store.writes, 2);
      expect(store.byDay[_date], {_item});
      expect(tester.widget<Checkbox>(_box).value, isTrue);
      await tester.tap(_box);
      await tester.pumpAndSettle();
      expect(find.text('0 / 7 완료'), findsOneWidget);
      expect(store.byDay[_date], isEmpty);
    },
  );

  testWidgets(
    'rapid duplicate taps write once, update the filter and announce success',
    (tester) async {
      final store = _Memory()..writeBarrier = Completer();
      await _mount(tester, store);
      await tester.tap(find.text('남은 항목만'));
      await tester.pumpAndSettle();
      await tester.tap(_box);
      await tester.tap(_box);
      await tester.pump();
      expect(store.writes, 1);
      expect(find.text('저장 중…'), findsOneWidget);
      expect(tester.widget<Checkbox>(_box).onChanged, isNull);
      store.writeBarrier!.complete();
      await tester.pumpAndSettle();
      expect(_box, findsNothing);
      expect(find.text('6개 남음'), findsOneWidget);
      expect(find.textContaining('완료로 저장했습니다.'), findsOneWidget);
      await tester.tap(find.text('남은 항목만'));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(_box).value, isTrue);
      final automatic = find.descendant(
        of: find.byKey(
          const ValueKey('today-session-checklist-item-performance_snapshot'),
        ),
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(automatic).onChanged, isNull);
    },
  );

  testWidgets(
    'a late read from an older scope cannot publish into the new scope',
    (tester) async {
      final old = _Memory()
        ..byDay[_date] = {_item}
        ..readBarrier = Completer();
      final container = await _mount(tester, old);
      expect(find.text('점검 기록 확인 중…'), findsOneWidget);
      final next = _Memory();
      container.updateOverrides([
        orderClockProvider.overrideWithValue(
          container.read(orderClockProvider),
        ),
        sessionChecklistStoreProvider.overrideWithValue(next),
      ]);
      await tester.pumpAndSettle();
      old.readBarrier!.complete();
      await tester.pumpAndSettle();
      expect(find.text('0 / 7 완료'), findsOneWidget);
      expect(tester.widget<Checkbox>(_box).value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late failure after a scope change clears filter and never offers retry on the new account',
    (tester) async {
      final old = _Memory()
        ..rejectWrite = true
        ..writeBarrier = Completer();
      final container = await _mount(tester, old);
      await tester.tap(find.text('남은 항목만'));
      await tester.pumpAndSettle();
      await tester.tap(_box);
      await tester.pump();
      final next = _Memory()..byDay[_date] = {_item};
      container.updateOverrides([
        orderClockProvider.overrideWithValue(
          container.read(orderClockProvider),
        ),
        sessionChecklistStoreProvider.overrideWithValue(next),
      ]);
      await tester.pumpAndSettle();
      old.writeBarrier!.complete();
      await tester.pumpAndSettle();
      expect(find.text('1 / 7 완료'), findsOneWidget);
      expect(tester.widget<Checkbox>(_box).value, isTrue);
      expect(find.text('저장 다시 시도'), findsNothing);
      expect(next.writes, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a tap on the midnight frame is discarded and the new key is read',
    (tester) async {
      var now = DateTime.utc(2026, 6, 10, 3, 59, 59);
      final store = _Memory()..byDay[_date] = {_item};
      await _mount(tester, store, clock: () => now);
      expect(find.text('1 / 7 완료'), findsOneWidget);
      now = DateTime.utc(2026, 6, 10, 4);
      await tester.tap(_box);
      await tester.pumpAndSettle();
      expect(store.writes, 0);
      expect(find.text('0 / 7 완료'), findsOneWidget);
      expect(find.textContaining('2026-06-10 ET'), findsOneWidget);
    },
  );

  testWidgets(
    'day rollover during write keeps the next list and its result isolated',
    (tester) async {
      var now = DateTime.utc(2026, 6, 10, 3, 59, 59);
      final store = _Memory()..writeBarrier = Completer();
      final container = await _mount(tester, store, clock: () => now);
      await tester.tap(_box);
      await tester.pump();
      now = DateTime.utc(2026, 6, 10, 4);
      container.invalidate(sessionNowEtProvider);
      await tester.pumpAndSettle();
      store.writeBarrier!.complete();
      await tester.pumpAndSettle();
      expect(find.text('0 / 7 완료'), findsOneWidget);
      expect(store.byDay.keys, [_date]);
      expect(find.textContaining('저장했습니다'), findsNothing);
    },
  );

  testWidgets('all groups are readable with 2x text on a narrow display', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _mount(tester, _Memory(), font: 2);
    for (final title in [
      '개장 전 준비',
      '개장 후 확인',
      '종가 점검',
      '마감 후 대조',
      '자동 저장 항목',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
