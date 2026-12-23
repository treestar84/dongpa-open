import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/dongpa/dongpa_simulator.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../data/reflection/reflection_store.dart';
import '../data/regime/regime_store.dart';
import '../domain/broker/broker_types.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/reflection/reflection_builder.dart';
import '../domain/reflection/reflection_models.dart';
import '../domain/regime/regime_models.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';
import 'regime_provider.dart';

/// 모듈 G — ReflectionStore를 브로커 스코프별로 분리한 인스턴스.
final reflectionStoreProvider = Provider<ReflectionStore>((ref) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return ReflectionStore(brokerScope: brokerScope);
});

/// dongpaState 로드 후 시즌 회고를 계산해 store에 멱등 upsert하고, 저장된 전체
/// 회고 리스트를 반환한다. 벤치마크는 priceData의 SOXL 시계열(state.prices)이다.
///
/// [buildSeasonReflections]는 종결된 시즌만 만들고 [ReflectionStore.upsertSeason]은
/// seasonNo 키로 멱등이라, 재계산·재호출해도 중복이 쌓이지 않는다. 자동 파라미터
/// 학습은 없다 — 결과는 레짐 제안에 병기되는 참고자료로만 쓰인다.
final seasonReflectionsProvider =
    FutureProvider.autoDispose<List<SeasonReflection>>((ref) async {
  final config = await ref.watch(dongpaEffectiveConfigProvider.future);
  final state = await ref.watch(dongpaStateProvider.future);
  final store = ref.watch(reflectionStoreProvider);
  final regimeHistory = await ref.watch(regimeStoreProvider).loadHistory();

  final prices = state.prices
      .map((bar) => (bar.date, bar.close))
      .toList(growable: false);
  if (prices.isNotEmpty) {
    final today = dongpaOperatingDate(config, now: ref.watch(dongpaNowProvider));
    final rows = simulate(
      config,
      prices,
      state.weekModes,
      NyseCalendarStore.holidays,
      today,
    );
    final bySeasonStart = buildRegimeBySeasonStart(rows, regimeHistory);
    final reflections = buildSeasonReflections(
      rows: rows,
      config: config,
      benchmarkPrices: prices,
      regimeBySeasonStart: bySeasonStart.isEmpty ? null : bySeasonStart,
    );
    for (final reflection in reflections) {
      await store.upsertSeason(reflection);
    }
  }

  return store.loadAll();
});

/// 시즌 번호 → 그 시즌 시작 시점의 레짐 판단 맵(H7). 각 시즌의 시작일(첫 SimRow)
/// 이전(포함)의 가장 최근 확정 이력에서 [RegimeDecision]을 최소 재구성한다 —
/// 확정 레코드에는 논거 스냅샷이 없으므로 level/bull/bear만으로 복원하고 논거는
/// 빈 리스트로 둔다(유사 시즌 비교는 level·netScore만 쓰므로 충분). 이력이 없으면
/// 빈 맵이라 신규 사용자 경로에서 regimeAtStart는 종전대로 null이다.
Map<int, RegimeDecision> buildRegimeBySeasonStart(
  List<SimRow> rows,
  List<ConfirmedRegimeRecord> regimeHistory,
) {
  if (regimeHistory.isEmpty) return const {};
  final sorted = List<ConfirmedRegimeRecord>.from(regimeHistory)
    ..sort((a, b) => a.date.compareTo(b.date));

  final seasonStart = <int, DateTime>{};
  for (final row in rows) {
    seasonStart.putIfAbsent(row.season, () => row.date);
  }

  final result = <int, RegimeDecision>{};
  for (final entry in seasonStart.entries) {
    final record = _recordOnOrBefore(sorted, entry.value);
    if (record == null) continue;
    result[entry.key] = RegimeDecision(
      level: record.level,
      bullScore: record.bullScore,
      bearScore: record.bearScore,
      topBull: const [],
      topBear: const [],
      asOf: record.date,
      dataAsOf: record.date,
    );
  }
  return result;
}

/// [sorted](날짜 오름차순)에서 [date] 이전(포함)의 가장 최근 확정 레코드. 없으면 null.
ConfirmedRegimeRecord? _recordOnOrBefore(
  List<ConfirmedRegimeRecord> sorted,
  DateTime date,
) {
  ConfirmedRegimeRecord? match;
  for (final record in sorted) {
    if (!record.date.isAfter(date)) {
      match = record;
    } else {
      break;
    }
  }
  return match;
}
