import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/reflection/reflection_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/data/regime/regime_store.dart';
import 'package:trade_bot/domain/reflection/reflection_builder.dart';
import 'package:trade_bot/domain/reflection/reflection_models.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/providers/reflection_provider.dart';

import 'support/fake_path_provider.dart';

SimRow _row({
  required DateTime date,
  required int tradingDay,
  required int season,
  required int holdingQty,
  required double totalAssets,
  required double capital,
  double? realizedPnl,
  DateTime? sellDate,
  DateTime? stopLossDate,
}) => SimRow(
  date: date,
  tradingDay: tradingDay,
  season: season,
  mode: DongpaMode.aggressive,
  seedAmount: 200.0,
  buyOrderPrice: 20.0,
  closePrice: 20.0,
  holdingQty: holdingQty,
  evaluationAmount: holdingQty * 20.0,
  cashBalance: totalAssets - holdingQty * 20.0,
  totalAssets: totalAssets,
  capital: capital,
  isRenewed: false,
  realizedPnl: realizedPnl,
  sellDate: sellDate,
  stopLossDate: stopLossDate,
);

RegimeDecision _regime({
  required RegimeLevel level,
  required double bullScore,
  required double bearScore,
}) => RegimeDecision(
  level: level,
  bullScore: bullScore,
  bearScore: bearScore,
  topBull: const [],
  topBear: const [],
  asOf: DateTime(2026, 1, 1),
  dataAsOf: DateTime(2026, 1, 1),
);

void main() {
  final config = DongpaConfig.defaultConfig;

  final benchmarkPrices = <(DateTime, double)>[
    (DateTime(2026, 1, 5), 20.0),
    (DateTime(2026, 1, 6), 21.0),
    (DateTime(2026, 1, 7), 22.0),
    (DateTime(2026, 1, 10), 20.0),
    (DateTime(2026, 1, 13), 25.0),
    (DateTime(2026, 1, 14), 25.0),
    (DateTime(2026, 1, 17), 25.0),
  ];

  // 시즌 1(종결, 손절로 청산) → 시즌 2(종결, 목표가 정상 청산) → 시즌 3(진행중, 제외).
  final rows = <SimRow>[
    _row(
      date: DateTime(2026, 1, 5),
      tradingDay: 1,
      season: 1,
      holdingQty: 10,
      totalAssets: 1000,
      capital: 1000,
    ),
    _row(
      date: DateTime(2026, 1, 6),
      tradingDay: 2,
      season: 1,
      holdingQty: 0,
      totalAssets: 950,
      capital: 950,
      realizedPnl: -50,
      sellDate: DateTime(2026, 1, 6),
      stopLossDate: DateTime(2026, 1, 6), // sellDate == stopLossDate → 손절
    ),
    _row(
      date: DateTime(2026, 1, 7),
      tradingDay: 3,
      season: 1,
      holdingQty: 0,
      totalAssets: 950,
      capital: 950,
    ),
    _row(
      date: DateTime(2026, 1, 10),
      tradingDay: 4,
      season: 2,
      holdingQty: 10,
      totalAssets: 1000,
      capital: 1000,
    ),
    _row(
      date: DateTime(2026, 1, 13),
      tradingDay: 5,
      season: 2,
      holdingQty: 0,
      totalAssets: 1080,
      capital: 1080,
      realizedPnl: 80,
      sellDate: DateTime(2026, 1, 13),
      stopLossDate: DateTime(2026, 1, 20), // sellDate != stopLossDate → 정상 청산
    ),
    _row(
      date: DateTime(2026, 1, 14),
      tradingDay: 6,
      season: 2,
      holdingQty: 0,
      totalAssets: 1080,
      capital: 1080,
    ),
    _row(
      date: DateTime(2026, 1, 17),
      tradingDay: 7,
      season: 3, // 진행중 — 제외 대상
      holdingQty: 5,
      totalAssets: 1080,
      capital: 1080,
    ),
  ];

  group('buildSeasonReflections', () {
    test('마지막 미종결 시즌을 제외하고 종결 시즌 2개만 반환한다', () {
      final result = buildSeasonReflections(
        rows: rows,
        config: config,
        benchmarkPrices: benchmarkPrices,
      );
      expect(result, hasLength(2));
      expect(result.map((r) => r.seasonNo), [1, 2]);
    });

    test('시즌 1: 실현손익/손절횟수/최대낙폭/벤치마크/알파를 정확히 계산한다', () {
      final result = buildSeasonReflections(
        rows: rows,
        config: config,
        benchmarkPrices: benchmarkPrices,
      );
      final s1 = result[0];
      expect(s1.span.start, DateTime(2026, 1, 5));
      expect(s1.span.end, DateTime(2026, 1, 7));
      expect(s1.realizedPnl, closeTo(-50, 1e-9));
      expect(s1.stopLossCount, 1);
      expect(s1.worstDrawdown, closeTo(0.05, 1e-9));
      // buy&hold: (22-20)/20 = 0.1, 시작 capital 1000 → benchmarkPnl 100
      expect(s1.benchmarkPnl, closeTo(100, 1e-9));
      expect(s1.alpha, closeTo(-150, 1e-9));
    });

    test('시즌 2: 손절 없이 목표가 정상청산, 낙폭 0', () {
      final result = buildSeasonReflections(
        rows: rows,
        config: config,
        benchmarkPrices: benchmarkPrices,
      );
      final s2 = result[1];
      expect(s2.span.start, DateTime(2026, 1, 10));
      expect(s2.span.end, DateTime(2026, 1, 14));
      expect(s2.realizedPnl, closeTo(80, 1e-9));
      expect(s2.stopLossCount, 0);
      expect(s2.worstDrawdown, closeTo(0, 1e-9));
      // buy&hold: (25-20)/20 = 0.25, 시작 capital 1000 → benchmarkPnl 250
      expect(s2.benchmarkPnl, closeTo(250, 1e-9));
      expect(s2.alpha, closeTo(-170, 1e-9));
    });

    test('시즌 그룹이 1개뿐이면(전부 진행중) 빈 리스트', () {
      final singleSeasonRows = rows.take(1).toList();
      final result = buildSeasonReflections(
        rows: singleSeasonRows,
        config: config,
        benchmarkPrices: benchmarkPrices,
      );
      expect(result, isEmpty);
    });

    test('regimeBySeasonStart 매핑을 시즌별로 반영한다', () {
      final regime1 = _regime(
        level: RegimeLevel.constructive,
        bullScore: 0.6,
        bearScore: 0.4,
      );
      final result = buildSeasonReflections(
        rows: rows,
        config: config,
        benchmarkPrices: benchmarkPrices,
        regimeBySeasonStart: {1: regime1},
      );
      expect(result[0].regimeAtStart, same(regime1));
      expect(result[1].regimeAtStart, isNull);
    });
  });

  group('buildRegimeBySeasonStart (H7 유사 시즌 배선)', () {
    ConfirmedRegimeRecord confirmed(
      DateTime date,
      RegimeLevel level, {
      double bull = 0.6,
      double bear = 0.4,
    }) => ConfirmedRegimeRecord(
      date: date,
      level: level,
      bullScore: bull,
      bearScore: bear,
    );

    test('시즌 시작일 이전(포함) 가장 최근 확정 이력을 매칭한다', () {
      // 시즌 1 시작 01-05, 시즌 2 시작 01-10.
      final history = [
        confirmed(DateTime(2026, 1, 4), RegimeLevel.constructive),
        confirmed(DateTime(2026, 1, 9), RegimeLevel.defensive),
      ];
      final map = buildRegimeBySeasonStart(rows, history);
      expect(map[1]!.level, RegimeLevel.constructive);
      expect(map[2]!.level, RegimeLevel.defensive);
      // netScore는 bull/bear로 복원된다.
      expect(map[1]!.netScore, closeTo((0.6 - 0.4) / 1.0, 1e-9));
    });

    test('이력이 없으면 빈 맵(신규 사용자 경로)', () {
      expect(buildRegimeBySeasonStart(rows, const []), isEmpty);
    });

    test('주입 이력 → 유사 시즌 non-null (전체 배선)', () {
      final history = [
        confirmed(DateTime(2026, 1, 4), RegimeLevel.constructive),
      ];
      final map = buildRegimeBySeasonStart(rows, history);
      final reflections = buildSeasonReflections(
        rows: rows,
        config: config,
        benchmarkPrices: benchmarkPrices,
        regimeBySeasonStart: map.isEmpty ? null : map,
      );
      expect(reflections[0].regimeAtStart, isNotNull);
      final similar = findSimilarSeasons(
        current: reflections[0].regimeAtStart!,
        history: reflections,
      );
      expect(similar, isNotEmpty);
    });
  });

  group('buildReflectionNote', () {
    test('결정론적 1문단 요약 포맷', () {
      final result = buildSeasonReflections(
        rows: rows,
        config: config,
        benchmarkPrices: benchmarkPrices,
      );
      expect(
        result[0].note,
        '시즌 1 (01-05~01-07): 실현 −\$50, B&H 대비 α −\$150, 손절 1회, 최대낙폭 5.0%.',
      );
      expect(
        result[1].note,
        '시즌 2 (01-10~01-14): 실현 +\$80, B&H 대비 α −\$170, 손절 0회, 최대낙폭 0.0%.',
      );
    });
  });

  group('findSimilarSeasons', () {
    test('RegimeLevel 일치 + netScore 근접 순으로 정렬하고, 불일치/null은 제외한다', () {
      final current = _regime(
        level: RegimeLevel.constructive,
        bullScore: 0.55,
        bearScore: 0.45, // netScore = 0.1
      );
      final near = SeasonReflection(
        seasonNo: 10,
        span: DateRange(start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 5)),
        configUsed: config,
        regimeAtStart: _regime(
          level: RegimeLevel.constructive,
          bullScore: 0.6,
          bearScore: 0.4, // netScore = 0.2, |0.2-0.1| = 0.1
        ),
        realizedPnl: 0,
        benchmarkPnl: 0,
        alpha: 0,
        stopLossCount: 0,
        worstDrawdown: 0,
        note: 'near',
      );
      final far = SeasonReflection(
        seasonNo: 11,
        span: DateRange(start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 5)),
        configUsed: config,
        regimeAtStart: _regime(
          level: RegimeLevel.constructive,
          bullScore: 0.9,
          bearScore: 0.1, // netScore = 0.8, |0.8-0.1| = 0.7
        ),
        realizedPnl: 0,
        benchmarkPnl: 0,
        alpha: 0,
        stopLossCount: 0,
        worstDrawdown: 0,
        note: 'far',
      );
      final wrongLevel = SeasonReflection(
        seasonNo: 12,
        span: DateRange(start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 5)),
        configUsed: config,
        regimeAtStart: _regime(
          level: RegimeLevel.riskOff,
          bullScore: 0.55,
          bearScore: 0.45,
        ),
        realizedPnl: 0,
        benchmarkPnl: 0,
        alpha: 0,
        stopLossCount: 0,
        worstDrawdown: 0,
        note: 'wrong-level',
      );
      final noRegime = SeasonReflection(
        seasonNo: 13,
        span: DateRange(start: DateTime(2026, 1, 1), end: DateTime(2026, 1, 5)),
        configUsed: config,
        regimeAtStart: null,
        realizedPnl: 0,
        benchmarkPnl: 0,
        alpha: 0,
        stopLossCount: 0,
        worstDrawdown: 0,
        note: 'no-regime',
      );

      final result = findSimilarSeasons(
        current: current,
        history: [far, wrongLevel, noRegime, near],
      );
      expect(result.map((r) => r.seasonNo), [10, 11]);
    });

    test('limit으로 개수를 제한한다', () {
      final current = _regime(
        level: RegimeLevel.neutral,
        bullScore: 0.5,
        bearScore: 0.5,
      );
      final history = List.generate(
        5,
        (i) => SeasonReflection(
          seasonNo: i,
          span: DateRange(
            start: DateTime(2026, 1, 1),
            end: DateTime(2026, 1, 5),
          ),
          configUsed: config,
          regimeAtStart: _regime(
            level: RegimeLevel.neutral,
            bullScore: 0.5 + i * 0.01,
            bearScore: 0.5 - i * 0.01,
          ),
          realizedPnl: 0,
          benchmarkPnl: 0,
          alpha: 0,
          stopLossCount: 0,
          worstDrawdown: 0,
          note: '',
        ),
      );
      final result = findSimilarSeasons(
        current: current,
        history: history,
        limit: 2,
      );
      expect(result, hasLength(2));
    });
  });

  group('SeasonReflection JSON round-trip', () {
    test('toJson/fromJson 왕복 시 필드가 보존된다', () {
      final regime = _regime(
        level: RegimeLevel.defensive,
        bullScore: 0.3,
        bearScore: 0.5,
      );
      final original = SeasonReflection(
        seasonNo: 4,
        span: DateRange(
          start: DateTime(2026, 2, 1),
          end: DateTime(2026, 2, 20),
        ),
        configUsed: config,
        regimeAtStart: regime,
        realizedPnl: 123.45,
        benchmarkPnl: 67.89,
        alpha: 55.56,
        stopLossCount: 2,
        worstDrawdown: 0.123,
        note: '시즌 4 요약',
      );

      final restored = SeasonReflection.fromJson(original.toJson());

      expect(restored.seasonNo, original.seasonNo);
      expect(restored.span.start, original.span.start);
      expect(restored.span.end, original.span.end);
      expect(restored.configUsed.seedSplit, original.configUsed.seedSplit);
      expect(restored.regimeAtStart!.level, original.regimeAtStart!.level);
      expect(
        restored.regimeAtStart!.bullScore,
        original.regimeAtStart!.bullScore,
      );
      expect(restored.realizedPnl, original.realizedPnl);
      expect(restored.benchmarkPnl, original.benchmarkPnl);
      expect(restored.alpha, original.alpha);
      expect(restored.stopLossCount, original.stopLossCount);
      expect(restored.worstDrawdown, original.worstDrawdown);
      expect(restored.note, original.note);
    });

    test('regimeAtStart가 null이면 null로 보존된다', () {
      final original = SeasonReflection(
        seasonNo: 5,
        span: DateRange(
          start: DateTime(2026, 3, 1),
          end: DateTime(2026, 3, 10),
        ),
        configUsed: config,
        regimeAtStart: null,
        realizedPnl: 0,
        benchmarkPnl: 0,
        alpha: 0,
        stopLossCount: 0,
        worstDrawdown: 0,
        note: '',
      );
      final restored = SeasonReflection.fromJson(original.toJson());
      expect(restored.regimeAtStart, isNull);
    });
  });

  group('ReflectionStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('reflection_store_test');
      PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    SeasonReflection reflection(int seasonNo, {String note = ''}) =>
        SeasonReflection(
          seasonNo: seasonNo,
          span: DateRange(
            start: DateTime(2026, 1, 1),
            end: DateTime(2026, 1, 10),
          ),
          configUsed: config,
          regimeAtStart: null,
          realizedPnl: seasonNo * 10.0,
          benchmarkPnl: 0,
          alpha: seasonNo * 10.0,
          stopLossCount: 0,
          worstDrawdown: 0,
          note: note,
        );

    test('빈 저장소는 빈 리스트를 반환한다', () async {
      const store = ReflectionStore();
      expect(await store.loadAll(), isEmpty);
    });

    test('append로 추가한 시즌 회고가 로드된다', () async {
      const store = ReflectionStore();
      await store.append(reflection(1));
      await store.append(reflection(2));

      final all = await store.loadAll();
      expect(all.map((r) => r.seasonNo), [1, 2]);
    });

    test('upsertSeason은 같은 seasonNo를 덮어쓴다(멱등)', () async {
      const store = ReflectionStore();
      await store.upsertSeason(reflection(1, note: 'first'));
      await store.upsertSeason(reflection(1, note: 'updated'));
      await store.upsertSeason(reflection(2, note: 'second'));

      final all = await store.loadAll();
      expect(all, hasLength(2));
      final s1 = all.firstWhere((r) => r.seasonNo == 1);
      expect(s1.note, 'updated');
    });

    test('brokerScope별로 별도 파일에 저장된다', () async {
      const kiwoomStore = ReflectionStore(brokerScope: 'kiwoom');
      const kisStore = ReflectionStore();

      await kiwoomStore.upsertSeason(reflection(1, note: 'kiwoom'));
      await kisStore.upsertSeason(reflection(1, note: 'kis'));

      expect((await kiwoomStore.loadAll()).single.note, 'kiwoom');
      expect((await kisStore.loadAll()).single.note, 'kis');
    });

    test('pathResolver를 직접 주입하면 그 경로를 사용한다', () async {
      final customFile = '${tempDir.path}/custom_reflections.json';
      final store = ReflectionStore(pathResolver: () async => customFile);

      await store.upsertSeason(reflection(7, note: 'custom-path'));

      expect(File(customFile).existsSync(), isTrue);
      expect((await store.loadAll()).single.note, 'custom-path');
    });
  });
}
