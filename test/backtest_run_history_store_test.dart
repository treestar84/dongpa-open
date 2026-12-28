// BacktestRunHistoryStore 단위 테스트. 직렬화 라운드트립, 최근 N건 상한,
// 손상 파일 폴백(JsonStore의 자가치유에 위임)을 검증한다.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/backtest/backtest_run_history_store.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/domain/backtest/backtest_stats.dart';
import 'package:trade_bot/domain/backtest/benchmark.dart';
import 'package:trade_bot/domain/backtest/monte_carlo.dart';

import 'support/fake_path_provider.dart';

const _stats = BacktestStats(
  totalReturnRate: 0.12,
  cagr: 0.14,
  sharpe: 1.1,
  sortino: 1.3,
  calmar: 2.0,
  maxDrawdownRate: 0.12,
  maxDrawdownDays: 10,
  sqn: 1.8,
  meanProfitPValue: 0.04,
  profitFactor: 1.6,
  winRate: 0.5,
  maxConsecutiveWins: 2,
  maxConsecutiveLosses: 1,
  tradeCount: 2,
  cashBlockedBuys: 5,
  annualVolatility: 0.2,
  exposureTimeRate: 0.6,
  avgHoldingDays: 14,
  bestTradePnl: 192,
  worstTradePnl: -50,
  avgWinPnl: 192,
  avgLossPnl: -50,
  expectancy: 71,
  kellyFraction: 0.3,
);

const _benchmark = BenchmarkStats(
  totalReturnRate: 0.08,
  cagr: 0.09,
  maxDrawdownRate: 0.1,
);

const _monteCarlo = MonteCarloResult(
  pathCount: 500,
  tradeCount: 2,
  totalReturn: (p05: -0.05, p25: 0.02, p50: 0.10, p75: 0.18, p95: 0.30),
  maxDrawdown: (p05: 0.05, p25: 0.09, p50: 0.14, p75: 0.20, p95: 0.28),
  lossProbability: 0.15,
);

BacktestRunHistoryEntry _entry({
  required String id,
  DateTime? executedAt,
  BacktestStrategy strategy = BacktestStrategy.dongpa,
  bool withMonteCarlo = true,
}) => BacktestRunHistoryEntry(
  id: id,
  executedAt: executedAt ?? DateTime(2026, 7, 15, 10, 0),
  strategy: strategy,
  symbol: 'SOXL',
  startDate: DateTime(2022, 1, 3),
  endDate: DateTime(2026, 1, 1),
  slippageBps: 5,
  configSnapshot: dongpaConfigSnapshot(
    seedSplit: 7,
    initialCapital: 10000,
    safeBuyRate: 0.03,
    safeSellRate: 0.02,
    safeHoldDays: 20,
    aggressiveBuyRate: 0.05,
    aggressiveSellRate: 0.04,
    aggressiveHoldDays: 7,
    renewalPeriod: 10,
    profitCompoundRate: 0.8,
    lossCompoundRate: 0.3,
    commissionRate: 0.0007,
  ),
  stats: _stats,
  benchmark: _benchmark,
  monteCarlo: withMonteCarlo
      ? BacktestHistoryMonteCarloSummary.fromResult(_monteCarlo)
      : null,
);

void main() {
  group('BacktestRunHistoryEntry 직렬화', () {
    test('toJson -> fromJson 라운드트립이 모든 필드를 보존한다(몬테카를로 포함)', () {
      final original = _entry(id: 'e1');
      final restored = BacktestRunHistoryEntry.fromJson(original.toJson());

      expect(restored.id, original.id);
      expect(restored.executedAt, original.executedAt);
      expect(restored.strategy, original.strategy);
      expect(restored.symbol, original.symbol);
      expect(restored.startDate, original.startDate);
      expect(restored.endDate, original.endDate);
      expect(restored.slippageBps, original.slippageBps);
      expect(restored.configSnapshot, original.configSnapshot);
      expect(restored.stats.totalReturnRate, original.stats.totalReturnRate);
      expect(restored.stats.sharpe, original.stats.sharpe);
      expect(restored.stats.cashBlockedBuys, 5);
      expect(restored.stats.meanProfitPValue, original.stats.meanProfitPValue);
      expect(
        restored.benchmark.totalReturnRate,
        original.benchmark.totalReturnRate,
      );
      expect(
        restored.monteCarlo?.totalReturnP50,
        original.monteCarlo?.totalReturnP50,
      );
      expect(
        restored.monteCarlo?.lossProbability,
        original.monteCarlo?.lossProbability,
      );
    });

    test('몬테카를로/종료일이 없으면 null로 왕복 보존된다', () {
      final original = BacktestRunHistoryEntry(
        id: 'e2',
        executedAt: DateTime(2026, 7, 15),
        strategy: BacktestStrategy.breakout,
        symbol: 'QQQ',
        startDate: DateTime(2023, 1, 1),
        slippageBps: 0,
        configSnapshot: breakoutConfigSnapshot(
          initialCapital: 10000,
          entryChannelDays: 20,
          exitChannelDays: 10,
          atrPeriod: 20,
          riskPerTradeRate: 0.01,
          stopLossAtrMultiple: 2.0,
          maxUnits: 4,
          pyramidSpacingAtrMultiple: 0.5,
          commissionRate: 0.0007,
        ),
        stats: _stats,
        benchmark: _benchmark,
      );
      final restored = BacktestRunHistoryEntry.fromJson(original.toJson());

      expect(restored.endDate, isNull);
      expect(restored.monteCarlo, isNull);
      expect(restored.strategy, BacktestStrategy.breakout);
      expect(restored.configSnapshot['entryChannelDays'], 20);
    });

    test('meanProfitPValue가 null이면 왕복 보존된다', () {
      final original = _entry(id: 'e3').stats;
      final withNullP = BacktestStats(
        totalReturnRate: original.totalReturnRate,
        cagr: original.cagr,
        sharpe: original.sharpe,
        sortino: original.sortino,
        calmar: original.calmar,
        maxDrawdownRate: original.maxDrawdownRate,
        maxDrawdownDays: original.maxDrawdownDays,
        sqn: original.sqn,
        meanProfitPValue: null,
        profitFactor: original.profitFactor,
        winRate: original.winRate,
        maxConsecutiveWins: original.maxConsecutiveWins,
        maxConsecutiveLosses: original.maxConsecutiveLosses,
        tradeCount: original.tradeCount,
      );
      final entry = BacktestRunHistoryEntry(
        id: 'e3',
        executedAt: DateTime(2026, 7, 15),
        strategy: BacktestStrategy.dongpa,
        symbol: 'SOXL',
        startDate: DateTime(2022, 1, 3),
        slippageBps: 0,
        configSnapshot: const {},
        stats: withNullP,
        benchmark: _benchmark,
      );
      final restored = BacktestRunHistoryEntry.fromJson(entry.toJson());
      expect(restored.stats.meanProfitPValue, isNull);
    });

    test('V2 출금 포함 성과와 종료일 경고를 왕복 보존한다', () {
      final original = BacktestRunHistoryEntry(
        id: 'v2-cashflow',
        executedAt: DateTime(2026, 7, 17),
        strategy: BacktestStrategy.dongpaV2,
        symbol: 'SOXL',
        startDate: DateTime(2025, 1, 2),
        slippageBps: 7,
        configSnapshot: const {'maxHorses': 7},
        stats: _stats,
        totalWealthStats: const BacktestStats(
          totalReturnRate: 0.22,
          cagr: 0.2,
          sharpe: 1,
          sortino: 1,
          calmar: 1,
          maxDrawdownRate: 0.1,
          maxDrawdownDays: 1,
          sqn: 1,
          meanProfitPValue: 0.1,
          profitFactor: 2,
          winRate: 0.5,
          maxConsecutiveWins: 1,
          maxConsecutiveLosses: 1,
          tradeCount: 2,
        ),
        cumulativeContributions: 200,
        cumulativeWithdrawals: 300,
        pendingForcedExitCount: 1,
        benchmark: _benchmark,
        schemaVersion: 3,
      );

      final restored = BacktestRunHistoryEntry.fromJson(original.toJson());
      expect(restored.strategy, BacktestStrategy.dongpaV2);
      expect(restored.totalWealthStats?.totalReturnRate, 0.22);
      expect(restored.cumulativeContributions, 200);
      expect(restored.cumulativeWithdrawals, 300);
      expect(restored.pendingForcedExitCount, 1);
    });

    test('정상 구버전 필드 누락과 명시적 손상은 구분하고 날짜 라벨을 유지한다', () {
      final row = _entry(id: 'legacy').toJson()
        ..remove('schemaVersion')
        ..remove('cumulativeContributions')
        ..remove('cumulativeWithdrawals')
        ..remove('pendingForcedExitCount')
        ..['startDate'] = '2020-02-29'
        ..['executedAt'] = '2026-07-15T10:35:27.134567+09:00';
      final stats = row['stats'] as Map;
      for (final key in [
        'cashBlockedBuys',
        'spanDays',
        'isAnnualized',
        'winCount',
        'lossCount',
        'meanProfitPValue',
        'annualVolatility',
        'exposureTimeRate',
        'avgHoldingDays',
        'bestTradePnl',
        'worstTradePnl',
        'avgWinPnl',
        'avgLossPnl',
        'expectancy',
        'kellyFraction',
      ]) {
        stats.remove(key);
      }
      final entry = BacktestRunHistoryEntry.fromJson(row);
      expect(entry.schemaVersion, 1);
      expect(entry.isLegacy, isTrue);
      expect(entry.stats.totalReturnRate, .12);
      expect(entry.stats.meanProfitPValue, isNull);
      expect(entry.startDate, DateTime(2020, 2, 29));
      expect(entry.executedAt, DateTime.utc(2026, 7, 15, 1, 35, 27, 134, 567));
      expect(entry.stats.cashBlockedBuys, 0);
      expect(entry.pendingForcedExitCount, 0);
    });

    test('행의 누락·역전·숫자 범위와 잘못된 날짜를 정상 통계로 복원하지 않는다', () {
      final row = _entry(id: 'entry').toJson();
      for (final (key, value) in <(String, Object?)>[
        ('id', ''),
        ('id', '  '),
        ('id', 'x\ny'),
        ('id', 10),
        ('executedAt', '2024-13-01T09:00:00.000'),
        ('executedAt', '2024-01-01T24:05:00.000'),
        ('executedAt', '2024-01-01T10:62:01.003'),
        ('executedAt', '2024-01-01T10:00:65.000Z'),
        ('executedAt', '2024-01-01T10:00:05.000+30:01'),
        ('startDate', '2023-02-29'),
        ('endDate', '2009-01-01'),
        ('symbol', ''),
        ('symbol', '/bad/path'),
        ('schemaVersion', 2.4),
        ('strategy', false),
        ('slippageBps', -5),
        ('slippageBps', 'NaN'),
        ('slippageBps', 1001),
        ('configSnapshot', {'fee': null}),
        ('configSnapshot', {'fee': double.nan}),
        ('stats', []),
        ('benchmark', {}),
        ('monteCarlo', {}),
        ('coverage', {}),
        ('provenance', 'bad'),
        ('costModel', {}),
        ('pendingForcedExitCount', -1),
        ('cumulativeWithdrawals', -2),
        ('cumulativeContributions', double.infinity),
        ('totalWealthStats', {}),
        ('engineConfigSnapshot', []),
      ]) {
        expect(
          () => BacktestRunHistoryEntry.fromJson({...row, key: value}),
          throwsFormatException,
          reason: '$key=$value',
        );
      }
      for (final (key, value) in <(String, Object?)>[
        ('totalReturnRate', 'Infinity'),
        ('totalReturnRate', 'NaN'),
        ('sharpe', null),
        ('profitFactor', '-Infinity'),
        ('calmar', 'NaN'),
        ('winRate', 1.01),
        ('tradeCount', -1),
        ('maxDrawdownRate', -1),
        ('maxDrawdownDays', 3.5),
        ('cashBlockedBuys', -1),
        ('isAnnualized', 'false'),
        ('meanProfitPValue', -.1),
        ('cagr', double.nan),
        ('annualVolatility', 'x'),
      ]) {
        expect(
          () => BacktestRunHistoryEntry.fromJson({
            ...row,
            'stats': {...row['stats'] as Map<String, dynamic>, key: value},
          }),
          throwsFormatException,
          reason: '$key=$value',
        );
      }
    });

    test('Infinity Calmar/Profit Factor는 JSON 문자열로 안전하게 왕복한다', () {
      final base = _entry(id: 'nonfinite');
      final entry = BacktestRunHistoryEntry(
        id: base.id,
        executedAt: base.executedAt,
        strategy: base.strategy,
        symbol: base.symbol,
        startDate: base.startDate,
        endDate: base.endDate,
        slippageBps: base.slippageBps,
        configSnapshot: base.configSnapshot,
        stats: const BacktestStats(
          totalReturnRate: 0.1,
          cagr: 0.1,
          sharpe: 0,
          sortino: 0,
          calmar: double.infinity,
          maxDrawdownRate: 0,
          maxDrawdownDays: 0,
          sqn: 0,
          meanProfitPValue: null,
          profitFactor: double.infinity,
          winRate: 1,
          maxConsecutiveWins: 1,
          maxConsecutiveLosses: 0,
          tradeCount: 1,
        ),
        benchmark: base.benchmark,
      );
      final json = entry.toJson();
      final stats = json['stats']! as Map<String, dynamic>;
      expect(stats['calmar'], 'Infinity');
      expect(stats['profitFactor'], 'Infinity');
      final restored = BacktestRunHistoryEntry.fromJson(json);
      expect(restored.stats.calmar.isInfinite, isTrue);
      expect(restored.stats.profitFactor.isInfinite, isTrue);
    });
  });

  group('BacktestRunHistoryStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync(
        'backtest_run_history_store_test',
      );
      PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('기록이 없으면 load()는 빈 리스트다', () async {
      const store = BacktestRunHistoryStore();
      expect(await store.load(), isEmpty);
    });

    test('append로 저장한 기록을 load에서 최신순으로 읽어온다', () async {
      const store = BacktestRunHistoryStore();
      await store.append(_entry(id: 'old', executedAt: DateTime(2026, 7, 10)));
      await store.append(_entry(id: 'new', executedAt: DateTime(2026, 7, 15)));

      final all = await store.load();
      expect(all.map((e) => e.id).toList(), ['new', 'old']);
    });

    test('최근 30건을 초과하면 오래된 기록부터 삭제된다', () async {
      const store = BacktestRunHistoryStore();
      // 오래된 것부터 33건 append(각기 다른 시각) → 최신 30건만 남아야 한다.
      for (var i = 0; i < 33; i++) {
        await store.append(
          _entry(
            id: 'e$i',
            executedAt: DateTime(2026, 1, 1).add(Duration(minutes: i)),
          ),
        );
      }

      final all = await store.load();
      expect(all, hasLength(BacktestRunHistoryStore.maxEntries));
      // 가장 최근(마지막 append, i=32)이 맨 앞이고 가장 오래된 3건(e0,e1,e2)은
      // 상한 초과로 삭제되어 없어야 한다.
      expect(all.first.id, 'e32');
      expect(all.map((e) => e.id), isNot(contains('e0')));
      expect(all.map((e) => e.id), isNot(contains('e1')));
      expect(all.map((e) => e.id), isNot(contains('e2')));
      expect(all.map((e) => e.id), contains('e3'));
    });

    test('delete는 지정한 id만 지운다', () async {
      const store = BacktestRunHistoryStore();
      await store.append(_entry(id: 'a', executedAt: DateTime(2026, 7, 1)));
      await store.append(_entry(id: 'b', executedAt: DateTime(2026, 7, 2)));

      final updated = await store.delete('a');
      expect(updated.map((e) => e.id), ['b']);
      expect((await store.load()).map((e) => e.id), ['b']);
    });

    test('동시 append는 어느 실행 기록도 유실하지 않는다', () async {
      const store = BacktestRunHistoryStore();

      await Future.wait([
        for (var i = 0; i < 12; i++)
          store.append(
            _entry(
              id: 'concurrent-$i',
              executedAt: DateTime(2026, 7, 15).add(Duration(minutes: i)),
            ),
          ),
      ]);

      final ids = (await store.load()).map((entry) => entry.id).toSet();
      expect(ids, {for (var i = 0; i < 12; i++) 'concurrent-$i'});
    });

    for (final field in [
      'strategy',
      'executedAt',
      'startDate',
      'stats',
      'schemaVersion',
    ]) {
      test(
        'unrecognized $field does not become a different strategy or a zero result',
        () {
          final row = _entry(id: 'test').toJson();
          row[field] = switch (field) {
            'strategy' => 'unknown-version',
            'executedAt' => 'not-a-date',
            'startDate' => '2026-02-30T00:00:00.000',
            'stats' => <String, dynamic>{},
            _ => 2047,
          };
          expect(
            () => BacktestRunHistoryEntry.fromJson(row),
            throwsFormatException,
          );
        },
      );
    }

    for (final mode in ['duplicate', 'data', 'shape']) {
      test(
        '30 good runs plus bad $mode stay readable without rewriting history',
        () async {
          const store = BacktestRunHistoryStore();
          final file = File(await AppPaths.backtestRunHistoryFile());
          await file.parent.create(recursive: true);
          final broken = _entry(id: 'damaged').toJson();
          final raw = jsonEncode([
            for (var i = 0; i < 30; i++) _entry(id: 'run-$i').toJson(),
            if (mode == 'shape') 'bad row',
            if (mode == 'data') {...broken, 'strategy': 'unknown-version'},
            if (mode == 'duplicate') ...[broken, broken],
          ]);
          await file.writeAsString(raw);
          final loaded = await store.load();
          expect(loaded, hasLength(30));
          expect(loaded.map((e) => e.id), isNot(contains('damaged')));
          await expectLater(
            store.append(_entry(id: 'extra')),
            throwsA(isA<StorageError>()),
          );
          await expectLater(
            store.delete('run-3'),
            throwsA(isA<StorageError>()),
          );
          await expectLater(
            store.delete('damaged'),
            throwsA(isA<StorageError>()),
          );
          expect(await file.readAsString(), raw);
        },
      );
    }
    for (final damaged in ['[{"id":"a"', '{}', 'null']) {
      test('전체 파일 손상과 번호가 붙은 격리본은 다시 읽어도 쓰기 금지 · $damaged', () async {
        const store = BacktestRunHistoryStore();
        final file = File(await AppPaths.backtestRunHistoryFile());
        await file.parent.create(recursive: true);
        await file.writeAsString(damaged);
        final first = await store.load();
        expect(first.blocked, isTrue);
        expect(first.unreadable, isTrue);
        expect(first, isEmpty);
        expect(await file.exists(), isFalse);
        final kept = await File(
          '${file.path}.corrupt',
        ).rename('${file.path}.corrupt.248');
        for (var i = 0; i < 2; i++) {
          final again = await const BacktestRunHistoryStore().load();
          expect(again.blocked, isTrue);
          await expectLater(
            store.append(_entry(id: 'new')),
            throwsA(isA<StorageError>()),
          );
          await expectLater(
            store.delete('missing'),
            throwsA(isA<StorageError>()),
          );
        }
        expect(await file.exists(), isFalse);
        expect(await kept.readAsString(), damaged);
        await file.writeAsString(jsonEncode([_entry(id: 'restored').toJson()]));
        final restored = await store.load();
        expect(restored.blocked, isFalse);
        expect(restored.single.id, 'restored');
        await store.append(_entry(id: 'new'));
        expect(await store.load(), hasLength(2));
        expect(await kept.readAsString(), damaged);
      });
    }

    test('손상된 행의 ID와 일치하는 정상 행도 선택하지 않는다. 원본 복원 뒤에만 수정을 허용한다', () async {
      const store = BacktestRunHistoryStore();
      final file = File(await AppPaths.backtestRunHistoryFile());
      await file.parent.create(recursive: true);
      final valid = _entry(id: 'same').toJson();
      final raw = jsonEncode([
        valid,
        {'id': 'same'},
        _entry(id: 'ok').toJson(),
        false,
      ]);
      await file.writeAsString(raw);
      final partial = await store.load();
      expect(partial.map((e) => e.id), ['ok']);
      expect(partial.rejected, 3);
      expect(partial.blocked, isTrue);
      expect(partial.unreadable, isFalse);
      expect(partial.clear, throwsUnsupportedError);
      await expectLater(store.delete('ok'), throwsA(isA<StorageError>()));
      expect(await file.readAsString(), raw);
      await file.writeAsString(jsonEncode([valid]));
      final updated = await store.append(_entry(id: 'two'));
      expect(updated.map((e) => e.id), unorderedEquals(['same', 'two']));
    });

    test('이전 버전에서 계산한 세 전략의 실행 기록은 다른 기록 추가·삭제 후에도 보존된다', () async {
      // Generated by a2a0cb6's runner + v3 writer with synthetic bars only.
      // Keep the historic payload independent of today's serializer.
      const store = BacktestRunHistoryStore();
      final fixture = File('test/fixtures/backtest_v3_synthetic.json');
      final original = await fixture.readAsString();
      final archived = jsonDecode(original) as List<dynamic>;
      final file = File(await AppPaths.backtestRunHistoryFile());
      await file.parent.create(recursive: true);
      await file.writeAsString(original);

      final entries = await store.load();
      expect(entries.blocked, isFalse);
      expect(entries.map((e) => e.strategy), [
        BacktestStrategy.breakout,
        BacktestStrategy.dongpaV2,
        BacktestStrategy.dongpa,
      ]);
      expect(entries.map((e) => e.stats.tradeCount), [5, 79, 38]);
      expect(entries.map((e) => e.coverage?.resultBarCount), everyElement(126));
      expect(
        entries.map((e) => e.costModel?.extraCostPerSideBps),
        everyElement(7.5),
      );
      expect(entries[1].cumulativeContributions, 6250);
      expect(
        entries[1].cumulativeWithdrawals,
        closeTo(35868.65893672024, 1e-8),
      );
      expect(entries.map((e) => e.toJson()).toList(), archived);
      expect(await file.readAsString(), original);

      final next = _entry(id: 'new', executedAt: DateTime.utc(2026, 12, 20));
      await store.append(next);
      final combined = await store.load();
      expect(combined.first.id, next.id);
      expect(combined.skip(1).map((e) => e.toJson()).toList(), archived);
      await store.delete(next.id, expected: combined.first);
      expect(jsonDecode(await file.readAsString()), archived);
    });

    test('검사한 후 바뀐 파일이나 같은 ID의 다른 내용은 지우지 않는다', () async {
      const store = BacktestRunHistoryStore();
      await store.append(_entry(id: 'one'));
      final file = File(await AppPaths.backtestRunHistoryFile());
      final original = (await store.load()).single;
      final replaced = jsonEncode([
        {
          ...original.toJson(),
          'future': {'extra': 'preserve'},
        },
      ]);
      await file.writeAsString(replaced);
      await expectLater(
        store.delete('one', expected: original),
        throwsA(isA<StorageError>()),
      );
      expect(await file.readAsString(), replaced);
      final fresh = (await store.load()).single;
      await expectLater(
        store.delete('other', expected: fresh),
        throwsA(isA<StorageError>()),
      );
      expect(await file.readAsString(), replaced);
      expect(await store.delete('one', expected: fresh), isEmpty);
    });

    test('추가 전에 모든 행을 다시 검사하고 새 항목 오류·중복·잘못된 상한에서 원본을 보존한다', () async {
      const store = BacktestRunHistoryStore();
      await store.append(_entry(id: 'one'));
      final file = File(await AppPaths.backtestRunHistoryFile());
      final before = await file.readAsString();
      await expectLater(
        store.append(_entry(id: '')),
        throwsA(isA<StorageError>()),
      );
      await expectLater(
        store.append(_entry(id: 'two'), limit: 0),
        throwsArgumentError,
      );
      expect(await file.readAsString(), before);
      final raw = jsonEncode([_entry(id: 'one').toJson(), {}]);
      await file.writeAsString(raw);
      await expectLater(
        store.append(_entry(id: 'two')),
        throwsA(isA<StorageError>()),
      );
      expect(await file.readAsString(), raw);
    });

    test('늦은 응답의 과거 기록이 새 기록을 밀어내지 않는다', () async {
      const store = BacktestRunHistoryStore();
      for (final day in [4, 7, 1]) {
        await store.append(
          _entry(id: 'day-$day', executedAt: DateTime(2026, 7, day)),
          limit: 2,
        );
      }
      expect((await store.load()).map((e) => e.id), ['day-7', 'day-4']);
    });

    test('기록 쓰기가 거부되더라도 운영체제 오류와 경로를 외부로 전달하지 않는다', () async {
      const store = BacktestRunHistoryStore();
      final file = await AppPaths.backtestRunHistoryFile();
      await Directory(file).create(recursive: true);
      await expectLater(
        store.append(_entry(id: 'blocked-write')),
        throwsA(
          isA<StorageError>().having(
            (e) => e.toString(),
            'message',
            allOf(
              isNot(contains(tempDir.path)),
              isNot(contains('FileSystemException')),
              isNot(contains('backtest_run_history.json')),
            ),
          ),
        ),
      );
      expect(await Directory(file).exists(), isTrue);
      expect(
        await tempDir
            .list()
            .where((entry) => entry.path.contains('.tmp.'))
            .isEmpty,
        isTrue,
      );
    });

    test('완전한 원본을 읽은 적 없는 같은 ID의 객체로는 알려지지 않은 필드를 삭제할 수 없다', () async {
      const store = BacktestRunHistoryStore();
      final file = File(await AppPaths.backtestRunHistoryFile());
      await file.parent.create(recursive: true);
      final unsaved = _entry(id: 'unread');
      final raw = jsonEncode([
        {...unsaved.toJson(), 'other': 42},
      ]);
      await file.writeAsString(raw);
      final read = (await store.load()).single;
      expect(read.sameRecord(unsaved), isFalse);
      expect(unsaved.sameRecord(read), isFalse);
      await expectLater(
        store.delete('unread', expected: unsaved),
        throwsA(isA<StorageError>()),
      );
      expect(await file.readAsString(), raw);
      expect(await store.delete('unread', expected: read), isEmpty);
    });

    test('현지와 UTC 표현이 섞인 같은 거래일과 서로 다른 오프셋의 실제 실행 시각을 분리한다', () async {
      const store = BacktestRunHistoryStore();
      for (final (start, end) in [
        ('2026-03-09T00:00:00.000', '2026-03-09T00:00:00.000Z'),
        ('2026-03-09T00:00:00.000Z', '2026-03-09T00:00:00.000'),
        ('2026-03-09T00:00:00+09:00', '2026-03-09T23:59:00-04:00'),
      ]) {
        final entry = BacktestRunHistoryEntry.fromJson({
          ..._entry(id: 'day').toJson(),
          'startDate': start,
          'endDate': end,
        });
        expect(entry.startDate.day, 9);
        expect(entry.endDate!.day, 9);
      }
      final file = File(await AppPaths.backtestRunHistoryFile());
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode([
          for (final (id, at) in [
            ('earlier', '2026-11-01T01:59:00-04:00'),
            ('later', '2026-11-01T01:01:00-05:00'),
          ])
            {..._entry(id: id).toJson(), 'executedAt': at},
        ]),
      );
      await store.append(
        _entry(id: 'middle', executedAt: DateTime.utc(2026, 11, 1, 6, 0)),
        limit: 2,
      );
      expect((await store.load()).map((e) => e.id), ['later', 'middle']);
    });

    test('two writers cannot create the same run ID', () async {
      const store = BacktestRunHistoryStore();
      await store.append(_entry(id: 'r'));
      await expectLater(
        store.append(_entry(id: 'r')),
        throwsA(isA<StorageError>()),
      );
      expect(await store.load(), hasLength(1));
    });
    test(
      'saving and deleting a different experiment preserves older unrecognized fields',
      () async {
        const store = BacktestRunHistoryStore();
        final file = File(await AppPaths.backtestRunHistoryFile());
        await file.parent.create(recursive: true);
        final existing = {
          ..._entry(id: 'existing').toJson(),
          'extraNote': {'tag': 'fixture'},
        };
        await file.writeAsString(jsonEncode([existing]));
        await store.append(_entry(id: 'another'));
        await store.delete('another');
        expect(jsonDecode(await file.readAsString()), [existing]);
      },
    );
    test('잘린 JSON은 격리하고 빈 조회 결과에서도 덮어쓰기를 차단한다', () async {
      const store = BacktestRunHistoryStore();
      final path = await AppPaths.backtestRunHistoryFile();
      await File(path).parent.create(recursive: true);
      await File(path).writeAsString('{ not valid json');

      final all = await store.load();
      expect(all, isEmpty);
      expect(File('$path.corrupt').existsSync(), isTrue);
      await expectLater(
        store.append(_entry(id: 'extra')),
        throwsA(isA<StorageError>()),
      );
      expect(await File(path).exists(), isFalse);
      expect(await File('$path.corrupt').readAsString(), '{ not valid json');
    });
  });

  group('computeBacktestConfigHash', () {
    test('같은 입력은 항상 같은 해시(결정론)', () {
      String hash() => computeBacktestConfigHash(
        symbol: 'SOXL',
        startDate: DateTime(2026, 1, 2),
        endDate: DateTime(2026, 7, 1),
        slippageBps: 5,
        configSnapshot: {'seedSplit': 7, 'initialCapital': 10000},
        engineConfigSnapshot: {'b': 2, 'a': 1},
      );
      expect(hash(), hash());
      expect(hash(), hasLength(16));
    });

    test('맵 키 순서와 무관하게 동일 해시(canonical)', () {
      final h1 = computeBacktestConfigHash(
        symbol: 'SOXL',
        startDate: DateTime(2026, 1, 2),
        slippageBps: 5,
        configSnapshot: {'a': 1, 'b': 2},
      );
      final h2 = computeBacktestConfigHash(
        symbol: 'SOXL',
        startDate: DateTime(2026, 1, 2),
        slippageBps: 5,
        configSnapshot: {'b': 2, 'a': 1},
      );
      expect(h1, h2);
    });

    test('입력이 다르면 해시가 다르다', () {
      final base = computeBacktestConfigHash(
        symbol: 'SOXL',
        startDate: DateTime(2026, 1, 2),
        slippageBps: 5,
        configSnapshot: {'seedSplit': 7},
      );
      final different = computeBacktestConfigHash(
        symbol: 'SOXL',
        startDate: DateTime(2026, 1, 2),
        slippageBps: 5,
        configSnapshot: {'seedSplit': 5},
      );
      expect(base, isNot(different));
    });

    test('configHash는 JSON 왕복에서 보존되고 레거시는 null', () {
      final entry = BacktestRunHistoryEntry(
        id: '1',
        executedAt: DateTime(2026, 7, 24),
        strategy: BacktestStrategy.dongpa,
        symbol: 'SOXL',
        startDate: DateTime(2026, 1, 2),
        slippageBps: 5,
        configSnapshot: const {'seedSplit': 7},
        stats: _stats,
        benchmark: _benchmark,
        configHash: 'abcd1234abcd1234',
      );
      final restored = BacktestRunHistoryEntry.fromJson(entry.toJson());
      expect(restored.configHash, 'abcd1234abcd1234');

      final legacyJson = entry.toJson()..remove('configHash');
      expect(BacktestRunHistoryEntry.fromJson(legacyJson).configHash, isNull);
    });
  });
}
