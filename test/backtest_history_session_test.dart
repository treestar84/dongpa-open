import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/backtest/backtest_run_history_store.dart';
import 'package:trade_bot/data/backtest/backtest_history_comparison.dart';
import 'package:trade_bot/domain/backtest/backtest_scenario.dart';
import 'package:trade_bot/presentation/verification/backtest_history_session.dart';
import 'support/lab_history.dart';

typedef _Runs = List<BacktestRunHistoryEntry>;

class _Store extends BacktestRunHistoryStore {
  final reads = <Completer<_Runs>>[];
  final writes = <Completer<_Runs>>[];
  final deletes = <Completer<_Runs>>[];
  final expectedRows = <BacktestRunHistoryEntry?>[];

  Future<_Runs> _schedule(List<Completer<_Runs>> queue) {
    final next = Completer<_Runs>();
    queue.add(next);
    return next.future;
  }

  @override
  Future<BacktestHistoryRead> load() async {
    final list = await _schedule(reads);
    return list is BacktestHistoryRead ? list : BacktestHistoryRead(list);
  }

  @override
  Future<_Runs> append(BacktestRunHistoryEntry entry, {int limit = 30}) =>
      _schedule(writes);
  @override
  Future<_Runs> delete(String id, {BacktestRunHistoryEntry? expected}) {
    expectedRows.add(expected);
    return _schedule(deletes);
  }
}

void main() {
  group('비교 가능성과 설정 동일성', () {
    final first = saved('one');
    for (final (label, other, reason) in [
      ('중복 선택', first, ComparisonBlock.selection),
      ('과거 형식', saved('two', schema: 1), ComparisonBlock.legacy),
      (
        '전략',
        saved('two', strategy: BacktestStrategy.dongpaV2),
        ComparisonBlock.strategy,
      ),
      ('종목', saved('two', symbol: 'QQQ'), ComparisonBlock.symbol),
      ('기간 누락', saved('two', noRange: true), ComparisonBlock.missingRange),
      ('역전', saved('two', first: 14), ComparisonBlock.missingRange),
      ('시작', saved('two', first: 3), ComparisonBlock.period),
      ('종료', saved('two', last: 12), ComparisonBlock.period),
      ('초기 기준점', saved('two', anchor: 0), ComparisonBlock.baseline),
      ('거래일 수', saved('two', sessions: 9), ComparisonBlock.sessions),
      ('시세 누락', saved('two', digest: ''), ComparisonBlock.missingMarket),
      (
        '앞 열 자리는 같은 시세',
        saved('two', digest: '${"a" * 63}b'),
        ComparisonBlock.market,
      ),
      ('엔진 누락', saved('two', engine: ' '), ComparisonBlock.missingEngine),
      (
        '엔진',
        saved('two', engine: 'backtest-engine-v3'),
        ComparisonBlock.engine,
      ),
      ('비용 미확인', saved('two', noCost: true), ComparisonBlock.missingCost),
      ('비용 불일치', saved('two', recorded: 8), ComparisonBlock.missingCost),
    ]) {
      test('비교를 보류한 이유 · $label', () {
        final check = BacktestHistoryComparison([first, other]);
        expect(check.comparable, isFalse);
        expect(check.blocks.keys, contains(reason));
        if (reason != ComparisonBlock.selection) {
          expect(check.blocks[reason], [1]);
        }
      });
    }
    test('첫 기록의 근거가 손상되면 그 기록만 경고하고 유효한 두 기록은 따로 대조한다', () {
      final bad = saved('incomplete', first: 15, digest: '', engine: ' ');
      final same = BacktestHistoryComparison([bad, first, saved('also')]);
      expect(same.blocks, {
        ComparisonBlock.missingRange: [0],
        ComparisonBlock.missingMarket: [0],
        ComparisonBlock.missingEngine: [0],
      });
      final diff = BacktestHistoryComparison([
        bad,
        first,
        saved(
          'other',
          first: 4,
          last: 10,
          sessions: 5,
          digest: 'c' * 64,
          engine: 'backtest-engine-v1',
        ),
      ]);
      for (final reason in [
        ComparisonBlock.period,
        ComparisonBlock.sessions,
        ComparisonBlock.engine,
        ComparisonBlock.market,
      ]) {
        expect(diff.blocks[reason], [2]);
      }
      final legacy = BacktestHistoryComparison([
        saved('old', schema: 1, sessions: 1, digest: 'b' * 64),
        first,
        saved('third'),
      ]);
      expect(legacy.blocks, {
        ComparisonBlock.legacy: [0],
      });
    });
    test('엔진 설정과 편도 추가 비용은 별도 항목으로 비교한다', () {
      final changedCost = BacktestHistoryComparison([
        first,
        saved('two', fee: 7),
      ]);
      expect(changedCost.comparable, isTrue);
      expect(changedCost.configuration, ConfigurationMatch.same);
      expect(changedCost.differentSurcharges, isTrue);
    });
    test('세 기록의 충돌은 첫 기록과 다른 항목별로 구분한다', () {
      final check = BacktestHistoryComparison([
        first,
        saved('two', last: 12, engine: 'backtest-engine-v2'),
        saved('three', last: 12, digest: 'b' * 64, sessions: 6),
      ]);
      expect(check.blocks[ComparisonBlock.period], [1, 2]);
      expect(check.blocks[ComparisonBlock.engine], [1]);
      expect(check.blocks[ComparisonBlock.market], [2]);
      expect(check.blocks[ComparisonBlock.sessions], [2]);
      expect(check.comparable, isFalse);
      expect(check.entries.clear, throwsUnsupportedError);
      expect(check.blocks.clear, throwsUnsupportedError);
      expect(
        check.blocks[ComparisonBlock.period]!.clear,
        throwsUnsupportedError,
      );
    });
    test('같은 시세에서 설정·수수료를 달리한 실험은 비교하되 같은 설정으로 취급하지 않는다', () {
      final same = BacktestHistoryComparison([first, saved('two', schema: 2)]);
      expect(same.comparable, isTrue);
      expect(same.configuration, ConfigurationMatch.same);
      final different = BacktestHistoryComparison([
        first,
        saved('two', parts: 7, fee: 5),
      ]);
      expect(different.comparable, isTrue);
      expect(different.configuration, ConfigurationMatch.different);
      expect(different.differentSurcharges, isTrue);
      final missing = BacktestHistoryComparison([
        first,
        saved('two', full: null),
      ]);
      expect(missing.comparable, isTrue);
      expect(missing.configuration, ConfigurationMatch.incomplete);
      final later = BacktestHistoryComparison([
        saved(
          'a',
          full: {
            'periods': [1, 2],
          },
        ),
        saved(
          'b',
          full: {
            'periods': [1, 5],
          },
        ),
      ]);
      expect(later.configuration, ConfigurationMatch.different);
      expect(later.comparable, isTrue);
      expect(BacktestHistoryComparison([]).comparable, isFalse);
      expect(BacktestHistoryComparison([first]).comparable, isFalse);
      expect(
        BacktestHistoryComparison([
          first,
          saved('a'),
          saved('b'),
          saved('c'),
        ]).comparable,
        isFalse,
      );
    });
  });

  group('기록 목록과 지연 작업', () {
    late _Store store;
    late BacktestHistorySession session;
    final a = saved('a'), b = saved('b'), c = saved('c'), d = saved('d');
    setUp(() {
      store = _Store();
      session = BacktestHistorySession(store);
    });
    tearDown(() => session.dispose());

    Future<void> load(_Runs rows) async {
      final pending = session.reload();
      store.reads.last.complete(rows);
      await pending;
    }

    test('뒤늦은 조회는 더 최근 조회와 추가 결과를 덮지 않는다', () async {
      final slow = session.reload();
      await load([b]);
      store.reads.first.complete([a]);
      await slow;
      expect(session.history.single.id, 'b');
      final delayed = session.reload();
      final write = session.append(c);
      store.writes.single.complete([c, b]);
      expect(await write, isTrue);
      store.reads.last.complete([a]);
      await delayed;
      expect(session.history, [c, b]);
      expect(session.busy, isFalse);
    });

    test('30건 상한에서 사라진 선택과 같은 ID로 교체된 기록은 자동 해제한다', () async {
      final rows = List.generate(30, (i) => saved('id-$i'));
      await load(rows);
      for (final id in ['id-29', 'id-10', 'id-2', 'id-8', 'absent']) {
        session.toggle(id);
      }
      expect(session.selection, hasLength(3));
      final append = session.append(a);
      store.writes.single.complete([a, ...rows.take(29)]);
      expect(await append, isTrue);
      expect(
        session.selection.map((e) => e.id),
        unorderedEquals(['id-10', 'id-2']),
      );
      expect(session.notice, contains('선택에서 뺐습니다'));
      await load([saved('id-2', parts: 8), saved('id-10')]);
      expect(session.selection.single.id, 'id-10');
      session.toggle('id-10');
      expect(session.selection, isEmpty);
    });

    test('저장 중복과 삭제 경쟁을 차단하고 삭제 뒤 새로운 결과를 직렬화한다', () async {
      await load([a, b]);
      session.toggle(a.id);
      final deleted = session.delete(a);
      expect(store.expectedRows.single, same(a));
      expect(await session.delete(a), isFalse);
      await session.reload();
      expect(store.reads, hasLength(1));
      final next = session.append(c);
      expect(store.writes, isEmpty);
      store.deletes.single.complete([b]);
      expect(await deleted, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(store.writes, hasLength(1));
      store.writes.single.complete([c, b]);
      expect(await next, isTrue);
      expect(session.history, [c, b]);
      expect(session.selection, isEmpty);
      expect(session.busy, isFalse);
    });

    test('손상된 목록은 조회만 허용하고 복구한 뒤에만 저장한다', () async {
      for (final state in [
        BacktestHistoryRead([a], rejected: 2),
        BacktestHistoryRead([], unreadable: true),
      ]) {
        await load(state);
        expect(session.canDelete, isFalse);
        expect(await session.append(d), isFalse);
        expect(await session.delete(a), isFalse);
        expect(store.deletes, isEmpty);
        expect(store.writes, isEmpty);
      }
      await load([a, b]);
      final pending = session.append(c);
      store.writes.single.complete([c, b, a]);
      expect(await pending, isTrue);
      expect(session.canDelete, isTrue);
    });

    test('실패한 삭제는 재조회로 교체된 행을 확인하고 원문 오류를 숨긴다', () async {
      await load([a, b]);
      session.toggle('a');
      final deleting = session.delete(a);
      store.deletes.single.completeError(StateError('private-name'));
      await Future<void>.delayed(Duration.zero);
      store.reads.last.complete([saved('a', fee: 5), b]);
      expect(await deleting, isFalse);
      expect(session.notice, contains('삭제하지 못했습니다'));
      expect(session.notice, isNot(contains('private-name')));
      expect(session.selection, isEmpty);
      expect(await session.delete(a), isFalse);
      expect(store.deletes, hasLength(1));
    });

    test('저장한 기록이 최신 목록에서 제외되면 성공으로 알리지 않는다', () async {
      await load([a]);
      final write = session.append(b);
      store.writes.single.complete([a]);
      expect(await write, isFalse);
      expect(session.history, [a]);
    });

    test('저장 실패 뒤 재조회도 실패하면 읽기 전용이고 예외 세부 정보는 남기지 않는다', () async {
      final pending = session.append(a);
      store.writes.single.completeError(StateError('secret/file'));
      await Future<void>.delayed(Duration.zero);
      store.reads.last.completeError(StateError('secret/account'));
      expect(await pending, isFalse);
      expect(session.history.unreadable, isTrue);
      expect(session.canDelete, isFalse);
      expect(session.notice, isNull);
    });

    test('화면이 닫힌 뒤의 조회는 알림을 보내지 않는다', () async {
      final other = BacktestHistorySession(store);
      var count = 0;
      other.addListener(() => count++);
      final pending = other.reload();
      other.dispose();
      store.reads.last.complete([a]);
      await pending;
      expect(count, 1);
    });
  });

  test('미국 거래일은 날짜를 보존하고 실행·비용 산출 시각은 같은 순간으로 변환한다', () {
    final row = saved('offset').toJson();
    const justAfterMidnight = '2026-03-02T00:15:00+09:00';
    final restored = BacktestRunHistoryEntry.fromJson({
      ...row,
      'executedAt': justAfterMidnight,
      'startDate': justAfterMidnight,
      'costModel': {
        ...row['costModel'] as Map<String, dynamic>,
        'valueSource': 'fillsP75',
        'calibrationSymbol': 'SOXL',
        'calibrationBuySamples': 20,
        'calibrationSellSamples': 24,
        'calibrationBuyP75Bps': 1.75,
        'calibrationSellP75Bps': 2.0,
        'calibrationQuantile': .75,
        'calibratedAtUtc': '2026-03-01T10:15:00-0500',
      },
    });
    expect(restored.startDate, DateTime.utc(2026, 3, 2));
    expect(restored.executedAt, DateTime.utc(2026, 3, 1, 15, 15));
    final cost = restored.costModel!;
    expect(cost.calibratedAtUtc, restored.executedAt);
    expect([cost.calibrationBuySamples, cost.calibrationSellSamples], [20, 24]);
    expect(
      [cost.calibrationBuyP75Bps, cost.calibrationSellP75Bps],
      [1.75, 2.0],
    );
    final serialized = jsonEncode(restored.toJson());
    expect(
      BacktestRunHistoryEntry.fromJson(jsonDecode(serialized)).toJson(),
      restored.toJson(),
    );
  });

  test('수익과 낙폭의 분위수는 동률을 허용하고 역순이면 기록을 보류한다', () {
    final row = saved('percentiles').toJson();
    const summary = {
      'pathCount': 500,
      'tradeCount': 2,
      'totalReturnP05': -.1,
      'totalReturnP50': .03,
      'totalReturnP95': .03,
      'maxDrawdownP05': .02,
      'maxDrawdownP50': .02,
      'maxDrawdownP95': .3,
      'lossProbability': .14,
    };
    BacktestRunHistoryEntry parse(Map<String, num> delta) =>
        BacktestRunHistoryEntry.fromJson({
          ...row,
          'monteCarlo': {...summary, ...delta},
        });
    expect(parse({}).toJson()['monteCarlo'], summary);
    for (final invalid in [
      {'totalReturnP05': .04},
      {'totalReturnP95': .02},
      {'maxDrawdownP05': .03},
      {'maxDrawdownP95': .01},
    ]) {
      expect(() => parse(invalid), throwsFormatException, reason: '$invalid');
    }
  });

  test('새 형식의 범위·비용·주간 캘리브레이션과 모르는 확장 필드를 검증한다', () {
    final row = saved('test', brokerScope: 'sensitive-scope').toJson();
    final input = jsonDecode(jsonEncode(row)) as Map<String, dynamic>;
    final original = BacktestRunHistoryEntry.fromJson(input);
    expect(original.toJson(), row);
    expect(
      original.sameRecord(BacktestRunHistoryEntry.fromJson(input)),
      isTrue,
    );
    expect(
      original.sameRecord(
        BacktestRunHistoryEntry.fromJson({...input, 'unknown': 1}),
      ),
      isFalse,
    );
    for (final (field, part, invalid) in <(String, String, Object?)>[
      ('coverage', 'issues', [false]),
      (
        'coverage',
        'issues',
        [
          {'severity': 'future'},
        ],
      ),
      ('coverage', 'effectiveEnd', '2026-02-01'),
      ('coverage', 'resultBarCount', -2),
      ('coverage', 'baselineDate', '2026-03-05'),
      ('provenance', 'fetchedAtUtc', 'not-a-time'),
      ('provenance', 'engineVersion', ''),
      ('costModel', 'extraCostPerSideBps', 4),
      ('costModel', 'calibrationQuantile', 1.1),
      ('costModel', 'calibrationSellSamples', 1.1),
      ('costModel', 'calibratedAtUtc', '2026-04-32'),
      ('stats', 'winCount', 2),
      ('stats', 'maxConsecutiveWins', 3),
      ('stats', 'maxConsecutiveLosses', 3),
      ('stats', 'totalReturnRate', 1e307),
      ('stats', 'cagr', 1e307),
    ]) {
      expect(
        () => BacktestRunHistoryEntry.fromJson({
          ...row,
          field: {...row[field] as Map<String, dynamic>, part: invalid},
        }),
        throwsFormatException,
        reason: '$field.$part',
      );
    }
  });
}
