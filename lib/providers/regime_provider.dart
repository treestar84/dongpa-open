import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/regime/regime_store.dart';
import '../domain/dongpa/dongpa_config.dart';
import '../domain/regime/regime_bridge.dart';
import '../domain/regime/regime_models.dart';
import '../domain/regime/regime_policy.dart';
import 'dongpa_provider.dart';
import 'indicator_provider.dart';
import 'macro_provider.dart';

/// 큰 루프(레짐 브리지) provider 배선. **아직 dongpaStateProvider는 이 파일을
/// watch하지 않는다** — L1(report-only) 단계로, 배선/UI는 후속 작업이다.
final regimeStoreProvider = Provider<RegimeStore>((_) => const RegimeStore());

final regimePolicyProvider = FutureProvider<RegimePolicy>((ref) async {
  return ref.watch(regimeStoreProvider).loadPolicy();
});

/// 거시 + 종목 지표 → RegimeDecision.
///
/// 종목 지표는 [selectedIndicatorStatusesProvider](선택된 시세 심볼 스코프)를
/// 그대로 채택한다. SOXL 전용 지표 provider가 별도로 생기면 교체 대상.
///
/// **히스테리시스 실배선(H1)**: regime_store의 확정 이력(일자별 raw 레벨)에서
///  1) 직전 확정 레벨과 2) 오늘의 raw 레벨이 연속 유지된 일수(consecutiveDays)를
/// 산출해 [evaluateRegime]에 전달한다. 이력이 비면 첫 확정(부트스트랩) 경로다.
/// 산출된 오늘의 raw 레벨은 하루 1회 멱등으로 [RegimeStore.appendConfirmed]에
/// 기록해 다음 날의 연속성 판정 재료로 남긴다.
///
/// **룩어헤드 가드(H2)**: 가격 데이터 최신 거래일을 [evaluateRegime]에 넘겨
/// 거시 관측 시점과 함께 dataAsOf를 정직하게 산출·검사한다.
final regimeDecisionProvider = FutureProvider<RegimeDecision>((ref) async {
  final macro = await ref.watch(macroDashboardProvider.future);
  final indicators = await ref.watch(selectedIndicatorStatusesProvider.future);
  final policy = await ref.watch(regimePolicyProvider.future);
  final store = ref.watch(regimeStoreProvider);
  final history = await store.loadHistory();
  final priceDataLastDate = await _priceDataLastDate(ref);
  final asOf = DateTime.now().toUtc();

  final previousConfirmed = policy.confirmedLevelFor(
    history.map((r) => r.level).toList(growable: false),
  );

  // 오늘의 raw 레벨을 먼저 산출(netScore는 히스테리시스 입력과 무관)해, 이력의
  // 말단 연속 구간에서 오늘 raw와 같은 날 수를 세어 consecutiveDays로 쓴다.
  final probe = evaluateRegime(
    macro: macro,
    indicators: indicators,
    policy: policy,
    asOf: asOf,
    priceDataLastDate: priceDataLastDate,
    previousConfirmedLevel: previousConfirmed,
  );
  final rawToday = policy.levelForNetScore(probe.netScore);
  final consecutiveDays = consecutivePriorRegimeDays(
    history: history,
    rawToday: rawToday,
    asOf: asOf,
  );

  final decision = evaluateRegime(
    macro: macro,
    indicators: indicators,
    policy: policy,
    asOf: asOf,
    priceDataLastDate: priceDataLastDate,
    previousConfirmedLevel: previousConfirmed,
    consecutiveDays: consecutiveDays,
  );

  // 오늘의 raw 레벨을 하루 1건 멱등 기록(중복 방지는 store가 담당). 이력 기록은
  // 부작용이라, 실패해도 오늘의 결정 자체는 반환한다 — 다음 빌드에서 재기록되는
  // 멱등 경로이므로 조용히 삼키지 않고 로깅만 남긴다.
  try {
    await store.appendConfirmed(
      ConfirmedRegimeRecord(
        date: asOf,
        level: rawToday,
        bullScore: decision.bullScore,
        bearScore: decision.bearScore,
      ),
    );
  } catch (e, st) {
    debugPrint('regimeDecisionProvider: 확정 이력 기록 실패 — $e\n$st');
  }

  return decision;
});

/// 가격 데이터 최신 거래일(룩어헤드 가드 재료). 조회 실패/무데이터면 null이라
/// 가드는 거시 관측 시점만으로 판정한다.
Future<DateTime?> _priceDataLastDate(Ref ref) async {
  try {
    final priceData = await ref.watch(dongpaPriceDataProvider.future);
    if (priceData.prices.isEmpty) return null;
    return DateTime.tryParse(priceData.prices.last.$1);
  } catch (_) {
    return null;
  }
}

/// 히스테리시스 확정 상태 뷰. [resolvedLevel]은 확정 이력·confirmDays를 반영해
/// 실제로 채택된 레벨, [rawLevel]은 오늘 netScore만으로 나온 원시 레벨이다. 둘이
/// 다르면 새 레벨이 아직 확정되지 않은(전환 관망) 상태다.
class RegimeConfirmation {
  const RegimeConfirmation({
    required this.rawLevel,
    required this.resolvedLevel,
    required this.isConfirmed,
    required this.confirmDays,
    this.progressDays = 0,
    this.previousConfirmed,
  });

  final RegimeLevel rawLevel;
  final RegimeLevel resolvedLevel;

  /// 오늘 원시 레벨이 채택 레벨과 같으면(=관망 없음) 확정으로 본다.
  final bool isConfirmed;

  /// 새 레벨 확정에 필요한 연속 유지일(정책값).
  final int confirmDays;

  /// 오늘까지 raw 레벨이 연속 유지된 일수(오늘 포함). 미확정 시 진행도
  /// [progressDays]/[confirmDays]로 표시한다(H1). confirmDays 이상이면 확정.
  final int progressDays;

  final RegimeLevel? previousConfirmed;
}

/// [regimeDecisionProvider]의 채택 레벨과 원시 레벨을 비교해 확정/관망 상태를 낸다.
/// 진행도는 확정 이력(decision provider가 오늘의 raw를 이미 append함)의 말단
/// 연속 구간 길이로 산출한다.
final regimeConfirmationProvider = FutureProvider<RegimeConfirmation>((
  ref,
) async {
  final decision = await ref.watch(regimeDecisionProvider.future);
  final policy = await ref.watch(regimePolicyProvider.future);
  final history = await ref.watch(regimeStoreProvider).loadHistory();
  final rawLevel = policy.levelForNetScore(decision.netScore);

  final priorLevels = history.map((r) => r.level).toList(growable: false);
  final previousConfirmed = policy.confirmedLevelFor(priorLevels);

  var progressDays = 0;
  for (final level in priorLevels.reversed) {
    if (level == rawLevel) {
      progressDays++;
    } else {
      break;
    }
  }

  return RegimeConfirmation(
    rawLevel: rawLevel,
    resolvedLevel: decision.level,
    isConfirmed: rawLevel == decision.level,
    confirmDays: policy.confirmDays,
    progressDays: progressDays,
    previousConfirmed: previousConfirmed,
  );
});

/// RegimeDecision + 현행 DongpaConfig → 조정 제안(없으면 null).
final regimeProposalProvider = FutureProvider<DongpaParamOverride?>((ref) async {
  final decision = await ref.watch(regimeDecisionProvider.future);
  final base = await ref.watch(dongpaConfigProvider.future);
  final policy = await ref.watch(regimePolicyProvider.future);
  return proposeOverride(decision, base, policy);
});

/// 최근 레짐 감사 레코드(승인/거부/제안). 감사 섹션 UI가 watch한다.
final regimeAuditRecentProvider = FutureProvider<List<RegimeAuditRecord>>((
  ref,
) async {
  return ref.watch(regimeStoreProvider).loadRecent(20);
});

/// 사용자가 RiskGate 통과 제안을 confirm하면 세팅되는 적용 중 override (L2).
///
/// 기본값은 null(미적용)이라 [dongpaEffectiveConfigProvider]는 base config를
/// 그대로 쓴다 — 기존 시뮬레이션 결과 불변. build()에서 [RegimeStore]의 영속
/// override를 비동기 하이드레이트해 재시작 후에도 적용 상태를 복원한다.
class ApprovedOverrideNotifier extends Notifier<DongpaParamOverride?> {
  @override
  DongpaParamOverride? build() {
    // 영속 override를 비동기로 복원. 초기값은 null이라 아직 로드 전에는 base
    // config가 쓰이고, 로드 완료 시 state가 갱신되면 effective config가 재계산된다.
    _hydrate();
    return null;
  }

  Future<void> _hydrate() async {
    try {
      final loaded = await ref.read(regimeStoreProvider).loadActiveOverride();
      if (loaded != null && !loaded.isEmpty) state = loaded;
    } catch (_) {
      // 저장소 접근 실패(테스트 환경 등)는 미적용(null)으로 폴백.
    }
  }

  /// override를 적용하고 영속화한다. RiskGate 승인 이후에만 호출된다.
  /// 활성 override와 별개로 lastApplied 마커도 남겨 주당 재변경 스로틀(M1)이
  /// 이후 재적용에도 작동하게 한다.
  Future<void> apply(DongpaParamOverride override, {DateTime? appliedAt}) async {
    state = override;
    final store = ref.read(regimeStoreProvider);
    final when = appliedAt ?? DateTime.now().toUtc();
    await store.saveActiveOverride(override);
    await store.saveLastApplied(override, when);
    ref.invalidate(regimeLastAppliedProvider);
  }

  /// 적용 중 override를 해제하고 영속 파일을 삭제한다.
  Future<void> release() async {
    state = null;
    await ref.read(regimeStoreProvider).clearActiveOverride();
  }
}

final approvedOverrideProvider =
    NotifierProvider<ApprovedOverrideNotifier, DongpaParamOverride?>(
      ApprovedOverrideNotifier.new,
    );

/// 마지막 적용 override + 적용 시각(release 후에도 잔존). RiskGate 주당 재변경
/// 스로틀(M1)의 lastApplied/lastAppliedAt 입력이다. 저장소 접근 실패(테스트 등)는
/// null로 폴백해 스로틀을 건너뛴다(신규/무이력 사용자 경로).
final regimeLastAppliedProvider = FutureProvider<AppliedOverrideRecord?>((
  ref,
) async {
  try {
    return await ref.watch(regimeStoreProvider).loadLastApplied();
  } catch (_) {
    return null;
  }
});

bool _isSameCalendarDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// 이력 말단에서 오늘 raw 레벨과 같은 레벨이 이어진 일수를 센다.
///
/// 오늘 자(asOf와 같은 달력일) 레코드는 제외(strictly-before)한다 — 같은 날
/// 재빌드 시 appendConfirmed로 적재된 오늘치가 이중 카운트되어 히스테리시스
/// 확정이 하루 앞당겨지는 것을 방지. 오늘 몫 +1은 evaluateRegime이 담당한다.
int consecutivePriorRegimeDays({
  required List<ConfirmedRegimeRecord> history,
  required RegimeLevel rawToday,
  required DateTime asOf,
}) {
  var days = 0;
  for (final record in history.reversed) {
    if (_isSameCalendarDay(record.date, asOf)) continue;
    if (record.level == rawToday) {
      days++;
    } else {
      break;
    }
  }
  return days;
}

/// base config + 승인된 override 합성. dongpaStateProvider가 이 provider를
/// 읽는다(설계도 §3 A) — override 미적용(기본)이면 base를 그대로 반환한다.
final dongpaEffectiveConfigProvider = FutureProvider<DongpaConfig>((ref) async {
  final base = await ref.watch(dongpaConfigProvider.future);
  final approved = ref.watch(approvedOverrideProvider);
  if (approved == null || approved.isEmpty) return base;
  return base.copyWith(
    seedSplit: approved.seedSplit,
    aggressiveBuyRate: approved.aggressiveBuyRate,
    safeHoldDays: approved.safeHoldDays,
    aggressiveHoldDays: approved.aggressiveHoldDays,
  );
});
