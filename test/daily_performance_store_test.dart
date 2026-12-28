import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/performance/daily_performance_store.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';

import 'support/fake_path_provider.dart';

DailyPerformance _snapshot({
  String date = '2026-07-14',
  double totalAssets = 12345678.9,
  double cashBalance = 2345678.9,
  int holdingQty = 12,
  double realizedPnlToDate = 543210.1,
  double unrealizedPnl = -1234.5,
  double drawdownRate = -0.0821,
}) => DailyPerformance(
  date: date,
  totalAssets: totalAssets,
  cashBalance: cashBalance,
  holdingQty: holdingQty,
  realizedPnlToDate: realizedPnlToDate,
  unrealizedPnl: unrealizedPnl,
  drawdownRate: drawdownRate,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DailyPerformance 직렬화', () {
    test('toJson -> fromJson 라운드트립이 모든 필드를 보존한다', () {
      final original = _snapshot();
      final restored = DailyPerformance.fromJson(original.toJson());

      expect(restored.date, original.date);
      expect(restored.totalAssets, original.totalAssets);
      expect(restored.cashBalance, original.cashBalance);
      expect(restored.holdingQty, original.holdingQty);
      expect(restored.realizedPnlToDate, original.realizedPnlToDate);
      expect(restored.unrealizedPnl, original.unrealizedPnl);
      expect(restored.drawdownRate, original.drawdownRate);
    });

    test('필드가 없는 JSON은 안전한 기본값으로 복원된다', () {
      final restored = DailyPerformance.fromJson(const {});

      expect(restored.date, '');
      expect(restored.totalAssets, 0);
      expect(restored.cashBalance, 0);
      expect(restored.holdingQty, 0);
      expect(restored.realizedPnlToDate, 0);
      expect(restored.unrealizedPnl, 0);
      expect(restored.drawdownRate, 0);
    });

    test('copyWith는 지정한 필드만 바꾼다', () {
      final original = _snapshot();
      final changed = original.copyWith(totalAssets: 999.0, holdingQty: 3);

      expect(changed.totalAssets, 999.0);
      expect(changed.holdingQty, 3);
      expect(changed.date, original.date);
      expect(changed.cashBalance, original.cashBalance);
      expect(changed.realizedPnlToDate, original.realizedPnlToDate);
      expect(changed.unrealizedPnl, original.unrealizedPnl);
      expect(changed.drawdownRate, original.drawdownRate);
    });
  });

  group('DailyPerformanceStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync(
        'daily_performance_store_test',
      );
      PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('스냅샷이 없으면 loadAll은 빈 리스트, latest는 null이다', () async {
      const store = DailyPerformanceStore();

      expect(await store.loadAll(), isEmpty);
      expect(await store.latest(), isNull);
    });

    test('upsert로 저장한 스냅샷을 loadAll/latest에서 그대로 읽어온다', () async {
      const store = DailyPerformanceStore();
      final entry = _snapshot();

      await store.upsert(entry);

      final all = await store.loadAll();
      expect(all, hasLength(1));
      expect(all.single.date, entry.date);
      expect(all.single.totalAssets, entry.totalAssets);

      final latest = await store.latest();
      expect(latest?.date, entry.date);
    });

    test('같은 날짜로 다시 upsert하면 갱신되고 중복 행이 생기지 않는다(멱등)', () async {
      const store = DailyPerformanceStore();
      await store.upsert(_snapshot(date: '2026-07-14', totalAssets: 100));
      await store.upsert(_snapshot(date: '2026-07-14', totalAssets: 200));

      final all = await store.loadAll();
      expect(all, hasLength(1));
      expect(all.single.totalAssets, 200);
    });

    test('여러 날짜를 upsert하면 날짜순으로 정렬되고 latest는 가장 최근 날짜다', () async {
      const store = DailyPerformanceStore();
      await store.upsert(_snapshot(date: '2026-07-10', totalAssets: 10));
      await store.upsert(_snapshot(date: '2026-07-14', totalAssets: 40));
      await store.upsert(_snapshot(date: '2026-07-12', totalAssets: 20));

      final all = await store.loadAll();
      expect(all.map((e) => e.date).toList(), [
        '2026-07-10',
        '2026-07-12',
        '2026-07-14',
      ]);

      final latest = await store.latest();
      expect(latest?.date, '2026-07-14');
      expect(latest?.totalAssets, 40);
    });

    test('brokerScope가 다르면 완전히 분리된 파일에 저장된다', () async {
      const kisStore = DailyPerformanceStore();
      const kiwoomStore = DailyPerformanceStore(brokerScope: 'kiwoom');

      await kisStore.upsert(_snapshot(date: '2026-07-14', totalAssets: 111));
      await kiwoomStore.upsert(_snapshot(date: '2026-07-14', totalAssets: 222));

      final kisLatest = await kisStore.latest();
      final kiwoomLatest = await kiwoomStore.latest();
      expect(kisLatest?.totalAssets, 111);
      expect(kiwoomLatest?.totalAssets, 222);
    });

    test(
      'prior peak ignores same-day, future, weekend, holiday and invalid observations',
      () async {
        final file = File('${tempDir.path}/history.json');
        final store = DailyPerformanceStore(
          pathResolver: () async => file.path,
        );
        final preserved = [
          for (final date in [
            '2026-11-21',
            '2026-11-26',
            '2026-11-30',
            '2029-01-02',
          ])
            {
              ..._snapshot(date: date, totalAssets: 99999).toJson(),
              'key': {'nested': date},
            },
          _snapshot(
            date: '2026-11-23',
            totalAssets: 50000,
            cashBalance: -1,
          ).toJson(),
          _snapshot(date: '2026-11-24', totalAssets: 125).toJson(),
          _snapshot(date: '2026-11-25', totalAssets: 100).toJson(),
        ];
        await file.writeAsString(
          jsonEncode([
            ...preserved,
            {
              ..._snapshot(date: '2026-11-27', totalAssets: 88888).toJson(),
              'extra': 'retain-me',
            },
          ]),
        );
        final today = _snapshot(date: '2026-11-27', totalAssets: 90).copyWith(
          phase: PerformancePhase.beforeClose,
          priceDate: '2026-11-25',
        );
        final saved = await store.recordSession(
          today,
          stillCurrent: () => true,
        );
        expect(saved?.drawdownRate, closeTo(-.28, .00001));
        final rows = (jsonDecode(await file.readAsString()) as List)
            .cast<Map<String, dynamic>>();
        expect(rows, hasLength(preserved.length + 1));
        for (final record in preserved) {
          expect(rows.singleWhere((r) => r['date'] == record['date']), record);
        }
        expect(
          rows.singleWhere((r) => r['date'] == today.date)['extra'],
          'retain-me',
        );
        expect((await store.loadAll()).first.priceDate, isNull);
        expect((await store.loadAll()).first.phase, isNull);
      },
    );

    test(
      'closing evidence wins in either concurrent write order and is not downgraded by legacy upserts',
      () async {
        final pre = _snapshot(date: '2026-11-27', totalAssets: 100).copyWith(
          phase: PerformancePhase.beforeClose,
          priceDate: '2026-11-25',
        );
        final close = pre.copyWith(
          totalAssets: 111,
          phase: PerformancePhase.afterClose,
          priceDate: '2026-11-27',
        );
        for (final reverse in [true, false]) {
          final file = File('${tempDir.path}/order-$reverse.json');
          DailyPerformanceStore store() =>
              DailyPerformanceStore(pathResolver: () async => file.path);
          await Future.wait([
            store().recordSession(
              reverse ? close : pre,
              stillCurrent: () => true,
            ),
            store().recordSession(
              reverse ? pre : close,
              stillCurrent: () => true,
            ),
          ]);
          final result = (await store().loadAll()).single;
          expect(result.totalAssets, 111);
          expect(result.phase, PerformancePhase.afterClose);
          expect(result.priceDate, close.date);
          final bytes = await file.readAsBytes();
          expect(
            await store().recordSession(pre, stillCurrent: () => true),
            isNull,
          );
          await store().upsert(_snapshot(date: close.date));
          expect(await file.readAsBytes(), bytes);
          await store().recordSession(
            close.copyWith(totalAssets: 112),
            stillCurrent: () => true,
          );
          expect((await store().loadAll()).single.totalAssets, 112);
        }
      },
    );

    test(
      'cancelled or inconsistent input never creates a history file',
      () async {
        final file = File('${tempDir.path}/check.json');
        final store = DailyPerformanceStore(
          pathResolver: () async => file.path,
        );
        final row = _snapshot(date: '2026-07-14').copyWith(
          phase: PerformancePhase.beforeClose,
          priceDate: '2026-07-13',
        );
        var checks = 0;
        expect(
          await store.recordSession(row, stillCurrent: () => ++checks == 1),
          isNull,
        );
        expect(checks, 2);
        for (final invalid in [
          _snapshot(),
          row.copyWith(priceDate: row.date),
          row.copyWith(phase: PerformancePhase.afterClose),
          row.copyWith(date: '2026-07-18'),
          row.copyWith(holdingQty: -1),
          row.copyWith(totalAssets: double.nan),
        ]) {
          await expectLater(
            store.recordSession(invalid, stillCurrent: () => true),
            throwsFormatException,
          );
        }
        expect(await file.exists(), isFalse);
      },
    );

    test(
      'unknown row formats, malformed dates and corrupt JSON cannot trigger a replacement',
      () async {
        final file = File('${tempDir.path}/bad.json');
        final store = DailyPerformanceStore(
          pathResolver: () async => file.path,
        );
        for (final malformed in [
          null,
          1,
          {'date': '2026-07-14'},
          _snapshot(date: '2026-02-31').toJson(),
          {..._snapshot().toJson(), 'phase': 'beforeClose'},
        ]) {
          final raw = jsonEncode([_snapshot().toJson(), malformed]);
          await file.writeAsString(raw);
          await expectLater(store.upsert(_snapshot()), throwsFormatException);
          expect(await file.readAsString(), raw);
        }
        await file.writeAsString('[broken');
        await expectLater(store.loadAll(), throwsA(isA<StorageError>()));
        await expectLater(
          store.upsert(_snapshot()),
          throwsA(isA<StorageError>()),
        );
        expect(await file.exists(), isFalse);
        expect(await File('${file.path}.corrupt').readAsString(), '[broken');
      },
    );
  });
}
