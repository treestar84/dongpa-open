import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as zones;
import 'package:timezone/timezone.dart' as tz;
import 'package:trade_bot/core/date_format.dart';
import 'package:trade_bot/core/time.dart';
import 'package:trade_bot/domain/orders/session_timeline.dart';
import 'package:trade_bot/presentation/today/session_schedule_card.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

DateTime _et(int month, int day, int hour, [int minute = 0, int second = 0]) =>
    tz.TZDateTime(etZone, 2026, month, day, hour, minute, second);

Future<ProviderContainer> _mount(
  WidgetTester tester,
  DateTime Function() now, {
  double scale = 1,
  ValueNotifier<bool>? enabled,
}) async {
  final container = ProviderContainer(
    overrides: [orderClockProvider.overrideWithValue(now)],
  );
  addTearDown(container.dispose);
  const card = SessionClockHost(
    child: SingleChildScrollView(child: SessionScheduleCard()),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: enabled == null
                ? card
                : ValueListenableBuilder(
                    valueListenable: enabled,
                    builder: (_, active, child) =>
                        TickerMode(enabled: active, child: child!),
                    child: card,
                  ),
          ),
        ),
      ),
    ),
  );
  // Keep the fake timer and the injected instant on the same boundary.
  await tester.pump();
  return container;
}

void main() {
  setUpAll(zones.initializeTimeZones);

  test(
    'the next NY opening converts as an instant across both DST changes',
    () {
      for (final (date, expected) in [
        (_et(3, 5, 18), '3/6 09:30 ET · 한국 3/6 23:30'),
        (_et(3, 6, 18), '3/9 09:30 ET · 한국 3/9 22:30'),
        (_et(10, 29, 18), '10/30 09:30 ET · 한국 10/30 22:30'),
        (_et(10, 30, 18), '11/2 09:30 ET · 한국 11/2 23:30'),
        (_et(11, 27, 12), '11/30 09:30 ET · 한국 11/30 23:30'),
        (_et(12, 24, 13), '12/28 09:30 ET · 한국 12/28 23:30'),
        (
          toEt(DateTime.utc(2026, 12, 28, 1)),
          '12/28 09:30 ET · 한국 12/28 23:30',
        ),
      ]) {
        expect(sessionTimeLabel(SessionSchedule(date).nextOpen!), expected);
      }
      expect(
        dateDash(adjacentSessionDay(_et(11, 27, 10), previous: true)!),
        '2026-11-25',
      );
    },
  );

  test('the schedule never infers sessions beyond calendar boundaries', () {
    for (final d in [DateTime(2023, 12, 29), DateTime(2029, 1, 2)]) {
      final schedule = SessionSchedule(d);
      expect(schedule.kind, SessionDay.uncovered);
      expect(schedule.nextCheck, isNull);
      expect(schedule.nextOpen, isNull);
      expect(schedule.active, isNull);
      expect(schedule.windows, isEmpty);
    }
    expect(adjacentSessionDay(DateTime(2024, 1, 2), previous: true), isNull);
    expect(sessionDay(DateTime(2024, 1, 1)), SessionDay.closed);
    final last = SessionSchedule(DateTime(2028, 12, 29, 18));
    expect(last.kind, SessionDay.trading);
    expect(last.nextOpen, isNull);
    expect(last.nextCheck, isNull);
    expect(SessionSchedule(DateTime(2028, 12, 31)).nextOpen, isNull);
  });

  test(
    'half-open reminders and the next slot use the same early-close windows',
    () {
      for (final (m, slot, next) in [
        (479, null, SessionSlot.preMarket),
        (480, SessionSlot.preMarket, SessionSlot.postOpenCheck),
        (570, SessionSlot.postOpenCheck, SessionSlot.locDeadline),
        (600, null, SessionSlot.locDeadline),
        (745, SessionSlot.locDeadline, SessionSlot.postClose),
        (775, null, SessionSlot.postClose),
        (785, SessionSlot.postClose, SessionSlot.preMarket),
        (900, null, SessionSlot.preMarket),
      ]) {
        final schedule = SessionSchedule(_et(11, 27, m ~/ 60, m % 60));
        expect(schedule.active, slot);
        expect(schedule.nextCheck!.slot, next);
      }
    },
  );

  for (final (month, day, hour) in [(11, 27, 12), (12, 28, 15)]) {
    testWidgets('KIS cutoff includes the exact instant only · $month/$day', (
      tester,
    ) async {
      var now = _et(month, day, hour, 49, 59);
      final container = await _mount(tester, () => now);
      expect(find.text('지금 · 종가 점검'), findsOneWidget);
      now = _et(month, day, hour, 50);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(container.read(sessionNowEtProvider).toUtc(), now.toUtc());
      expect(find.text('KIS SOXL 접수 마감됨'), findsNothing);
      now = now.add(const Duration(microseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(container.read(sessionNowEtProvider).toUtc(), now.toUtc());
      expect(
        container.read(sessionCurrentSlotProvider),
        SessionSlot.locDeadline,
      );
      expect(find.text('KIS SOXL 접수 마감됨'), findsOneWidget);
      now = _et(month, day, hour, 59);
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(find.text('KIS SOXL 접수 마감됨'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('session-schedule-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('KIS SOXL 접수 마감됨'), findsNWidgets(2));
      expect(
        find.textContaining('한국 11/28 02:50'),
        month == 11 ? findsWidgets : findsNothing,
      );
    });
  }

  testWidgets(
    'minute ticks update a stale 09:59 slot without rerunning day dependencies',
    (tester) async {
      var now = _et(6, 9, 9, 59, 59);
      final container = await _mount(tester, () => now);
      var days = 0;
      final observation = Provider((ref) {
        ref.watch(sessionTradingDateProvider);
        return ++days;
      });
      final watch = container.listen(
        observation,
        (_, _) {},
        fireImmediately: true,
      );
      addTearDown(watch.close);
      expect(
        container.read(sessionCurrentSlotProvider),
        SessionSlot.postOpenCheck,
      );
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(container.read(sessionCurrentSlotProvider), isNull);
      expect(find.text('다음 · 종가 점검'), findsOneWidget);
      for (var i = 0; i < 60; i++) {
        now = now.add(const Duration(minutes: 1));
        await tester.pump(const Duration(minutes: 1));
      }
      expect(days, 1);
      now = _et(6, 10, 0);
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(
        dateDash(container.read(sessionTradingDateProvider)),
        '2026-06-10',
      );
      expect(days, 2);
    },
  );

  testWidgets('offstage and background clocks stop and recompute on return', (
    tester,
  ) async {
    var now = _et(6, 9, 9, 59);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    final container = await _mount(tester, () => now, enabled: visible);
    visible.value = false;
    await tester.pump();
    now = _et(6, 9, 10, 1);
    await tester.pump(const Duration(minutes: 3));
    expect(
      container.read(sessionCurrentSlotProvider),
      SessionSlot.postOpenCheck,
    );
    visible.value = true;
    await tester.pumpAndSettle();
    expect(container.read(sessionCurrentSlotProvider), isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = _et(6, 9, 16, 10);
    await tester.pump(const Duration(minutes: 3));
    expect(container.read(sessionCurrentSlotProvider), isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(container.read(sessionCurrentSlotProvider), SessionSlot.postClose);
  });

  testWidgets(
    'narrow large text preserves both dates, early close and all windows',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _mount(tester, () => _et(11, 27, 12, 30), scale: 2);
      await tester.tap(find.byKey(const ValueKey('session-schedule-toggle')));
      await tester.pumpAndSettle();
      expect(find.text('정규장 조기 폐장'), findsOneWidget);
      expect(find.textContaining('한국 11/30 23:30'), findsOneWidget);
      expect(find.textContaining('한국 11/28 03:00'), findsOneWidget);
      expect(find.textContaining('한국 11/27 23:30–11/28 00:00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (d, expected) in [
    (DateTime.utc(2026, 12, 28, 1), '미국 휴장일'),
    (DateTime.utc(2029, 1, 2, 14), '미국 거래일 달력 범위 밖'),
  ]) {
    testWidgets('no checklist or inferred cutoff · $expected', (tester) async {
      final container = await _mount(tester, () => d);
      expect(find.text(expected), findsOneWidget);
      expect(await container.read(sessionChecklistProvider.future), isEmpty);
      await tester.tap(find.byKey(const ValueKey('session-schedule-toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('KIS SOXL'), findsNothing);
      if (d.year == 2026) {
        expect(find.textContaining('한국 12/28 23:30'), findsWidgets);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
