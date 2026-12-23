import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/time.dart';
import '../core/trading_date.dart';
import '../data/dongpa/dongpa_daily_runner.dart';
import '../data/dongpa/dongpa_rehearsal_store.dart';
import '../domain/dongpa/dongpa_rehearsal.dart';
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
  const DongpaRehearsalView(this.session, this.days);
  final DongpaRehearsalSnapshot? session;
  final List<Map<String, Object?>> days;
  String get totalFees => days
      .fold<double>(0, (sum, row) {
        final j = jsonDecode(row['payload'] as String) as Map;
        return sum +
            double.parse(
              (j['settlement'] as Map?)?['feesUsd'] as String? ?? '0',
            );
      })
      .toStringAsFixed(4);
}

/// The persistent machine takes ET clock instants. This UI driver deliberately
/// accelerates a SYNTHETIC calendar; it cannot enable live unattended trading.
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
  Timer? _timer;
  String? _token, _id;
  int _epoch = 0;
  bool _busy = false, _disposed = false;
  Future<void> initialize() async {
    try {
      await store.recover();
      await _load();
    } catch (e, s) {
      if (!_disposed) state = AsyncError(e, s);
    }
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
    await pause();
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final created = await store.create(
        sampleDongpaRehearsal(scenario: scenario, sellPriority: sellPriority),
      );
      _id = created.id;
      await _load();
    } catch (e, s) {
      if (!_disposed) state = AsyncError(e, s);
    } finally {
      _busy = false;
    }
  }

  Future<void> start({bool continuous = true}) async {
    if (_busy || _disposed) return;
    final current = state.valueOrNull?.session;
    if (current == null || current.status != 'paused') return;
    final epoch = ++_epoch;
    _busy = true;
    try {
      _id = current.id;
      final token = await store.start(current.id);
      if (epoch != _epoch || _disposed) {
        await store.pause(current.id, token: token);
        return;
      }
      _token = token;
      await _load();
      if (epoch != _epoch || _disposed) {
        await store.pause(current.id, token: token);
        return;
      }
      if (continuous) {
        _timer = Timer.periodic(interval, (_) => unawaited(advance()));
      }
    } catch (e, s) {
      if (!_disposed) state = AsyncError(e, s);
    } finally {
      _busy = false;
    }
    await advance();
    if (!continuous) await pause();
  }

  Future<void> advance() async {
    final id = _id, token = _token, epoch = _epoch;
    if (id == null || token == null || _busy || _disposed) return;
    _busy = true;
    try {
      final session = await store.read(id);
      if (session.status != 'running' ||
          session.cursor >= session.definition.days.length) {
        _timer?.cancel();
        _token = null;
        await _load();
        return;
      }
      final day = session.definition.days[session.cursor];
      final jobs = await store.days(id);
      final prepared = jobs.any((j) => j['trading_date'] == day.date);
      final minute = prepared ? day.closeMinute + 5 : 600;
      final date = parseTradingDate(day.date);
      if (epoch != _epoch || _disposed) return;
      await runner.tick(
        id,
        token,
        tz.TZDateTime(
          etZone,
          date.year,
          date.month,
          date.day,
          minute ~/ 60,
          minute % 60,
        ),
        active: true,
      );
      if (!_disposed) {
        await _load();
        if (state.valueOrNull?.session?.status != 'running') {
          _timer?.cancel();
          _token = null;
        }
      }
    } catch (e, s) {
      _timer?.cancel();
      _token = null;
      await store.pause(id, token: token);
      if (!_disposed) state = AsyncError(e, s);
    } finally {
      _busy = false;
    }
  }

  Future<void> pause() async {
    _epoch++;
    _timer?.cancel();
    _timer = null;
    final id = _id, token = _token;
    _token = null;
    if (id == null || token == null) return;
    try {
      await store.pause(id, token: token);
      await _load();
    } catch (e, s) {
      if (!_disposed) state = AsyncError(e, s);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _timer?.cancel();
    final id = _id, token = _token;
    if (id != null && token != null) {
      unawaited(store.pause(id, token: token).catchError((_) {}));
    }
    super.dispose();
  }
}
