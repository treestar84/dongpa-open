import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/regime/regime_store.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';
import 'package:trade_bot/domain/regime/regime_policy.dart';
import 'package:trade_bot/domain/regime/risk_gate.dart';
import 'package:trade_bot/presentation/regime/regime_dashboard_cards.dart';
import 'package:trade_bot/presentation/regime/regime_proposal_card.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/reflection_provider.dart';
import 'package:trade_bot/providers/regime_confirm_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

/// path_provider를 건드리지 않는 인메모리 RegimeStore(위젯 테스트용).
class _FakeRegimeStore extends RegimeStore {
  _FakeRegimeStore() : super();

  DongpaParamOverride? _active;
  final List<RegimeAuditRecord> _audit = [];
  final List<ConfirmedRegimeRecord> _history = [];

  /// 테스트가 주입하는 lastApplied 마커(주당 재변경 스로틀 M1 검증용).
  AppliedOverrideRecord? lastApplied;

  /// 테스트가 초기값을 주입하고 savePolicy 호출 결과를 관찰할 수 있는
  /// 인메모리 정책 저장소.
  RegimePolicy policy = RegimePolicy.defaults();
  final List<RegimePolicy> savedPolicies = [];

  @override
  Future<RegimePolicy> loadPolicy() async => policy;

  @override
  Future<void> savePolicy(RegimePolicy p) async {
    policy = p;
    savedPolicies.add(p);
  }

  @override
  Future<DongpaParamOverride?> loadActiveOverride() async => _active;

  @override
  Future<void> saveActiveOverride(DongpaParamOverride override) async {
    _active = override;
  }

  @override
  Future<void> clearActiveOverride() async {
    _active = null;
  }

  @override
  Future<void> appendAudit(RegimeAuditRecord record) async {
    _audit.add(record);
  }

  @override
  Future<List<RegimeAuditRecord>> loadRecent(int count) async => _audit;

  @override
  Future<List<ConfirmedRegimeRecord>> loadHistory() async => _history;

  @override
  Future<void> appendConfirmed(ConfirmedRegimeRecord record) async {
    _history.add(record);
  }

  @override
  Future<ConfirmedRegimeRecord?> latestConfirmed() async =>
      _history.isEmpty ? null : _history.last;

  @override
  Future<AppliedOverrideRecord?> loadLastApplied() async => lastApplied;

  @override
  Future<void> saveLastApplied(
    DongpaParamOverride override,
    DateTime appliedAt,
  ) async {
    lastApplied = AppliedOverrideRecord(
      override: override,
      appliedAt: appliedAt,
    );
  }
}

RegimeDecision _decision(RegimeLevel level) => RegimeDecision(
  level: level,
  bullScore: 3.2,
  bearScore: 1.4,
  topBull: const [
    RegimeEvidence(
      sourceId: 'macro.growthCycle',
      stance: RegimeStance.bull,
      weight: 0.9,
      rationale: '경기사이클 · 확장',
    ),
    RegimeEvidence(
      sourceId: 'indicator.trendTemplate',
      stance: RegimeStance.bull,
      weight: 0.8,
      rationale: '추세 템플릿 · 강세',
    ),
  ],
  topBear: const [
    RegimeEvidence(
      sourceId: 'macro.volatility',
      stance: RegimeStance.bear,
      weight: 0.6,
      rationale: '변동성 · 경계',
    ),
  ],
  asOf: DateTime.utc(2026, 7, 14, 12),
  dataAsOf: DateTime.utc(2026, 7, 14, 11),
);

DongpaParamOverride _proposal(RegimeLevel level, {int seedSplit = 6}) =>
    DongpaParamOverride(seedSplit: seedSplit, basis: _decision(level));

Widget _host(Widget child, List<Override> overrides) => ProviderScope(
  overrides: overrides,
  child: MaterialApp(home: Scaffold(body: child)),
);

void main() {
  testWidgets('레짐 카드는 레벨 배지·강세/약세 바를 보여주고 탭하면 논거 모달을 연다', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const RegimeStatusCard(), [
        regimeDecisionProvider.overrideWith(
          (ref) async => _decision(RegimeLevel.constructive),
        ),
        regimeConfirmationProvider.overrideWith(
          (ref) async => const RegimeConfirmation(
            rawLevel: RegimeLevel.constructive,
            resolvedLevel: RegimeLevel.constructive,
            isConfirmed: true,
            confirmDays: 3,
          ),
        ),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('레짐 판단'), findsOneWidget);
    expect(find.text('건설적'), findsWidgets);
    expect(find.text('확정'), findsOneWidget);
    expect(find.textContaining('강세 3.2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('regime-status-card-tap')));
    await tester.pumpAndSettle();

    expect(find.text('강세 논거'), findsOneWidget);
    expect(find.text('경기사이클 · 확장'), findsOneWidget);
    expect(find.textContaining('순점수'), findsOneWidget);
  });

  testWidgets('제안 행 confirm → RiskGate 승인 시 approvedOverride가 세팅된다', (
    tester,
  ) async {
    final store = _FakeRegimeStore();
    final proposal = _proposal(RegimeLevel.defensive);

    await tester.pumpWidget(
      _host(const RegimeProposalCard(), [
        regimeStoreProvider.overrideWithValue(store),
        regimeProposalProvider.overrideWith((ref) async => proposal),
        dongpaConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaStateProvider.overrideWith(
          (ref) async => throw StateError('holdingQty=0 fallback'),
        ),
        seasonReflectionsProvider.overrideWith((ref) async => const []),
        regimeEvidenceBuilderProvider.overrideWithValue(
          (override) async => const BacktestEvidence(
            candidateWorstDrawdown: 0.10,
            baseWorstDrawdown: 0.12,
          ),
        ),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('레짐 제안'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('regime-proposal-row')));
    await tester.pumpAndSettle();

    expect(find.text('레짐 조정 제안'), findsOneWidget);
    expect(find.textContaining('분할 수 5 → 6'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('regime-confirm-apply')));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(RegimeProposalCard)),
    );
    final applied = container.read(approvedOverrideProvider);
    expect(applied, isNotNull);
    expect(applied!.seedSplit, 6);
    // 적용 후 배지 표시.
    expect(find.text('레짐 조정 적용 중'), findsOneWidget);
  });

  testWidgets('제안 confirm → RiskGate 거부(낙폭 악화) 시 미적용 + 사유 표시', (tester) async {
    final store = _FakeRegimeStore();
    final proposal = _proposal(RegimeLevel.defensive);

    await tester.pumpWidget(
      _host(const RegimeProposalCard(), [
        regimeStoreProvider.overrideWithValue(store),
        regimeProposalProvider.overrideWith((ref) async => proposal),
        dongpaConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaStateProvider.overrideWith(
          (ref) async => throw StateError('holdingQty=0 fallback'),
        ),
        seasonReflectionsProvider.overrideWith((ref) async => const []),
        regimeEvidenceBuilderProvider.overrideWithValue(
          (override) async => const BacktestEvidence(
            candidateWorstDrawdown: 0.20,
            baseWorstDrawdown: 0.12,
          ),
        ),
      ]),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('regime-proposal-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('regime-confirm-apply')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('regime-confirm-rejection')),
      findsOneWidget,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(RegimeProposalCard)),
    );
    expect(container.read(approvedOverrideProvider), isNull);
    expect(find.text('레짐 조정 적용 중'), findsNothing);
  });

  testWidgets('제안 confirm → 7일 내 재적용은 주당 스로틀(M1)로 거부된다', (tester) async {
    final store = _FakeRegimeStore();
    // 3일 전 seedSplit을 적용한 이력을 주입 → seedSplit 재변경은 7일 내 금지.
    store.lastApplied = AppliedOverrideRecord(
      override: _proposal(RegimeLevel.defensive, seedSplit: 6),
      appliedAt: DateTime.now().toUtc().subtract(const Duration(days: 3)),
    );
    final proposal = _proposal(RegimeLevel.defensive, seedSplit: 6);

    await tester.pumpWidget(
      _host(const RegimeProposalCard(), [
        regimeStoreProvider.overrideWithValue(store),
        regimeProposalProvider.overrideWith((ref) async => proposal),
        dongpaConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaStateProvider.overrideWith(
          (ref) async => throw StateError('holdingQty=0 fallback'),
        ),
        seasonReflectionsProvider.overrideWith((ref) async => const []),
        regimeEvidenceBuilderProvider.overrideWithValue(
          (override) async => const BacktestEvidence(
            candidateWorstDrawdown: 0.10,
            baseWorstDrawdown: 0.12,
          ),
        ),
      ]),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('regime-proposal-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('regime-confirm-apply')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('regime-confirm-rejection')),
      findsOneWidget,
    );
    // 사전 판정 목록 + 거부 배너 양쪽에 표기된다.
    expect(find.textContaining('seed_split_weekly'), findsWidgets);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(RegimeProposalCard)),
    );
    expect(container.read(approvedOverrideProvider), isNull);
  });

  testWidgets('레짐 조정 활성 스위치를 탭하면 정책이 저장되고 제안 카드 노출 조건이 갱신된다', (
    tester,
  ) async {
    final store = _FakeRegimeStore();
    // 초기 정책은 비활성 — 스위치는 꺼진 상태로 시작한다.
    store.policy = RegimePolicy.defaults();
    final proposal = _proposal(RegimeLevel.defensive);

    await tester.pumpWidget(
      _host(const RegimeProposalCard(), [
        regimeStoreProvider.overrideWithValue(store),
        regimeProposalProvider.overrideWith((ref) async => proposal),
        dongpaConfigProvider.overrideWith(
          (ref) async => DongpaConfig.defaultConfig,
        ),
        dongpaStateProvider.overrideWith(
          (ref) async => throw StateError('holdingQty=0 fallback'),
        ),
        seasonReflectionsProvider.overrideWith((ref) async => const []),
        regimeEvidenceBuilderProvider.overrideWithValue(
          (override) async => const BacktestEvidence(
            candidateWorstDrawdown: 0.10,
            baseWorstDrawdown: 0.12,
          ),
        ),
      ]),
    );
    await tester.pumpAndSettle();

    final switchFinder = find.byKey(
      const ValueKey('regime-policy-enabled-switch'),
    );
    expect(switchFinder, findsOneWidget);
    final before = tester.widget<SwitchListTile>(switchFinder);
    expect(before.value, isFalse);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    // savePolicy(enabled: true)가 저장소에 반영됐는지 확인.
    expect(store.savedPolicies, hasLength(1));
    expect(store.savedPolicies.single.enabled, isTrue);
    expect(store.policy.enabled, isTrue);

    // regimePolicyProvider invalidate 후 스위치가 새 값을 반영한다.
    final after = tester.widget<SwitchListTile>(switchFinder);
    expect(after.value, isTrue);
  });
}
