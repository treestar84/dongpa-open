import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/time.dart';
import '../core/trading_date.dart';
import '../data/dongpa/dongpa_daily_runner.dart';
import '../data/dongpa/dongpa_rehearsal_store.dart';
import '../domain/dongpa/dongpa_rehearsal.dart';
import '../domain/dongpa/rehearsal_report.dart';
import 'broker_provider.dart';

final dongpaRehearsalStoreProvider = Provider(
  (ref) => DongpaRehearsalStore(ref.watch(orderDatabaseOpenerProvider)),
);
final dongpaRehearsalControllerProvider =
    StateNotifierProvider<
      DongpaRehearsalController,
      AsyncValue<DongpaRehearsalView>
    >((ref) {
      final controller = DongpaRehearsalController(
        ref.watch(dongpaRehearsalStoreProvider),
      );
      unawaited(controller.initialize());
      return controller;
    });

class DongpaRehearsalView {
  DongpaRehearsalView(this.session, this.days) {
    final current = session;
    if (current != null) {
      // Validate all lazily decoded header fields before publishing to widgets.
      current.ledger;
      current.message;
      report = RehearsalReport.read(
        definition: current.definition,
        cursor: current.cursor,
        status: current.status,
        rows: days,
      );
    } else {
      report = null;
    }
  }
  final DongpaRehearsalSnapshot? session;
  final List<Map<String, Object?>> days;
  late final RehearsalReport? report;
  String? get totalFees => report?.totalFees?.toStringAsFixed(4);
}

/// Only the synthetic clock runs here. Commands serialize, while pause
/// revokes the next tick synchronously, including during an awaited start.
class DongpaRehearsalController
    extends StateNotifier<AsyncValue<DongpaRehearsalView>> {
  DongpaRehearsalController(
    this.store, {
    this.interval = const Duration(milliseconds: 600),
  }) : runner = DongpaDailyRunner(store),
       super(const AsyncLoading());

  final DongpaRehearsalStore store;
  final DongpaDailyRunner runner;
  final Duration interval;
  Future<void> _tail = Future.value();
  Timer? _timer;
  String? _token, _id;
  Object? _owner;
  int _epoch = 0;
  bool _disposed = false,
      _starting = false,
      _creating = false,
      _advancing = false;

  bool _current(int epoch) => !_disposed && epoch == _epoch;

  void _cancel() {
    _epoch++;
    _timer?.cancel();
    _timer = null;
    _owner = null;
  }

  Future<void> _release() async {
    final id = _id, token = _token;
    _token = null;
    if (id != null && token != null) await store.pause(id, token: token);
  }

  Future<void> _serialize(Future<void> Function() operation) {
    _tail = _tail.then((_) async {
      if (_disposed) return;
      try {
        await operation();
      } catch (error, stack) {
        _cancel();
        try {
          await _release();
        } catch (stopError, stopStack) {
          if (!_disposed) state = AsyncError(stopError, stopStack);
          return;
        }
        if (!_disposed) state = AsyncError(error, stack);
      }
    });
    return _tail;
  }

  Future<void> initialize() {
    _cancel();
    return _serialize(() async {
      state = const AsyncLoading();
      await _release();
      await store.recover();
      await _load();
    });
  }

  Future<void> _load() async {
    final session = _id == null ? await store.latest() : await store.read(_id!);
    final days = session == null
        ? <Map<String, Object?>>[]
        : await store.days(session.id);
    if (!_disposed) state = AsyncData(DongpaRehearsalView(session, days));
  }

  Future<void> create(
    RehearsalScenario scenario, {
    bool sellPriority = false,
  }) async {
    if (_creating || _disposed) return;
    _creating = true;
    _cancel();
    try {
      await _serialize(() async {
        // A failed stop may have cleared the in-memory token without
        // persisting the stop. Do not create until that orphan is paused.
        final recovering = state.hasError;
        if (recovering) state = const AsyncLoading();
        await _release();
        if (recovering) await store.recover();
        if (_disposed) return;
        final created = await store.create(
          sampleDongpaRehearsal(scenario: scenario, sellPriority: sellPriority),
        );
        _id = created.id;
        await _load();
      });
    } finally {
      _creating = false;
    }
  }

  bool get _canStart =>
      !_disposed &&
      !_starting &&
      !_creating &&
      _token == null &&
      state.asData?.value.session?.status == 'paused' &&
      state.asData?.value.report?.next != null;

  /// Offstage cards in other navigators share the same controller. Only the
  /// card that initiated this run owns its automatic lifecycle stop.
  Future<void> startFrom(Object owner, {bool continuous = true}) {
    if (!_canStart) return Future.value();
    _owner = owner;
    return start(continuous: continuous);
  }

  Future<void> pauseFrom(Object owner) {
    if (!identical(_owner, owner)) return Future.value();
    _owner = null;
    return pause();
  }

  Future<void> start({bool continuous = true}) async {
    if (!_canStart) return;
    _starting = true;
    final epoch = _epoch;
    final current = state.requireValue.session!;
    try {
      await _serialize(() async {
        if (!_current(epoch)) return;
        _id = current.id;
        _token = await store.start(current.id);
        if (!_current(epoch)) return;
        await _load();
        if (!_current(epoch)) return;
        await _step(epoch);
        if (!_current(epoch) || _token == null) return;
        if (continuous) {
          _schedule(epoch);
        } else {
          _cancel();
          await _release();
          await _load();
        }
      });
    } finally {
      _starting = false;
    }
  }

  void _schedule(int epoch) {
    _timer?.cancel();
    if (!_current(epoch) || _token == null) return;
    // A slow SQLite operation must not accumulate missed timer callbacks.
    _timer = Timer(interval, () {
      if (_current(epoch)) unawaited(advance());
    });
  }

  Future<void> advance() async {
    if (_disposed || _starting || _advancing || _token == null) return;
    final epoch = _epoch;
    _advancing = true;
    _timer?.cancel();
    try {
      await _serialize(() async {
        if (!_current(epoch)) return;
        await _step(epoch);
        _schedule(epoch);
      });
    } finally {
      _advancing = false;
    }
  }

  Future<void> _step(int epoch) async {
    final id = _id, token = _token;
    if (id == null || token == null || !_current(epoch)) return;
    // Read the persisted stage again in case a previous process stopped
    // between persisting an intent and its synthetic receipt.
    final session = await store.read(id);
    if (!_current(epoch)) return;
    if (session.status != 'running') {
      _cancel();
      _token = null;
      await _load();
      return;
    }
    final report = RehearsalReport.read(
      definition: session.definition,
      cursor: session.cursor,
      status: session.status,
      rows: await store.days(id),
    );
    if (!_current(epoch)) return;
    final next = report.next;
    if (next == null) throw const FormatException('연습 단계를 확인할 수 없습니다.');
    final date = parseTradingDate(next.day.date);
    await runner.tick(
      id,
      token,
      tz.TZDateTime(
        etZone,
        date.year,
        date.month,
        date.day,
        next.minute ~/ 60,
        next.minute % 60,
      ),
      active: true,
    );
    if (!_current(epoch)) return;
    await _load();
    if (!_current(epoch)) return;
    final view = state.requireValue;
    if (view.session?.status != 'running' || view.report?.damaged == true) {
      _cancel();
      await _release();
      if (view.session?.status == 'running') await _load();
    }
  }

  Future<void> pause() {
    _cancel();
    return _serialize(() async {
      if (_token == null) return;
      await _release();
      await _load();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel();
    unawaited(_tail.then((_) => _release()).catchError((_) {}));
    super.dispose();
  }
}
