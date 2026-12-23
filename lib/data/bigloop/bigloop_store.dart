/// 큰루프의 다이얼 설정과 배분 계획을 저장한다.
/// 기존 JsonStore + AppPaths 브로커 스코프 패턴을 따른다.
library;

import 'package:collection/collection.dart';

import '../../core/error.dart';
import '../../domain/bigloop/allocation_policy.dart'
    show defaultRiskBudgets, riskBudgetProblem;
import '../../domain/bigloop/bigloop_models.dart';
import '../../domain/bigloop/drawdown_gate.dart';
import '../../domain/dongpa/dongpa_capital_adjustment.dart';
import '../../domain/strategy/strategy_allocation.dart';
import '../../domain/bigloop/plan_apply.dart';
import '../../domain/bigloop/plan_lifecycle.dart';
import '../persistence/json_store.dart';
import '../policy/account_policy_documents.dart';
import '../persistence/paths.dart';

/// [brokerScope]는 BrokerId.storageKey('kis' | 'kiwoom')다. 기본값(null)/`kis`는
/// 기존(레거시, 접미사 없는) 파일명을 그대로 사용한다 — strategy_settings_store.dart와
/// 동일 규칙.
class BigLoopStore {
  const BigLoopStore({
    this.brokerScope,
    this.policyWriter,
    this.documents,
    this.registeredBudgets,
  });

  final Future<List<RiskBudget>> Function()? registeredBudgets;
  Future<List<RiskBudget>> _defaults() async => registeredBudgets == null
      ? defaultRiskBudgetList()
      : await registeredBudgets!();

  final AccountPolicyDocuments? documents;

  final String? brokerScope;
  final Future<void> Function(String path, Map<String, dynamic> policy)?
  policyWriter;

  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String path, Future<T> Function() operation) {
    final previous = _writeLocks[path] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>((_) {}, onError: (_, _) {});
    _writeLocks[path] = tail;
    tail.whenComplete(() {
      if (identical(_writeLocks[path], tail)) _writeLocks.remove(path);
    });
    return result;
  }

  Future<Map<String, dynamic>?> _loadPolicy() async {
    if (await documents?.isScoped ?? false) {
      final value = await documents!.read('bigloop');
      return value == null ? null : validatePolicy(value);
    }
    return JsonStore.readParsedStrict(
      await AppPaths.bigloopPolicyFile(brokerScope: brokerScope),
      validatePolicy,
    );
  }

  static Map<String, dynamic> emptyPolicy() => {
    'schema_version': 1,
    'revision': 1,
    'current': null,
    'history': <dynamic>[],
    'adjustments': <dynamic>[],
    'allocations': <dynamic>[],
    'decided_ids': <dynamic>[],
  };

  /// Validate an entire generation before any reader can use one of its parts.
  static Map<String, dynamic> validatePolicy(Map<String, dynamic> json) {
    if (json['schema_version'] != 1 ||
        json['revision'] is! int ||
        (json['revision'] as int) < 1 ||
        !json.containsKey('current') ||
        !json.containsKey('allocations')) {
      throw const FormatException('통합 배분 원장 형식 오류');
    }
    final current = json['current'];
    if (current != null) _parsePlan(current);
    final history = (json['history'] as List).map(_parsePlan).toList();
    final adjustmentIds = <String>{};
    for (final value in json['adjustments'] as List) {
      final adjustment = DongpaCapitalAdjustment.fromJson(
        (value as Map).cast<String, dynamic>(),
      );
      if (adjustment.id.isEmpty ||
          !adjustmentIds.add(adjustment.id) ||
          !adjustment.targetCapital.isFinite ||
          adjustment.targetCapital <= 0) {
        throw const FormatException('자본 조정 형식 오류');
      }
    }
    if (json['allocations'] != null) {
      final allocationIds = <String>{};
      for (final value in json['allocations'] as List) {
        final allocation = StrategyAllocation.fromJson(
          (value as Map).cast<String, dynamic>(),
        );
        if (allocation.strategyId.isEmpty ||
            !allocationIds.add(allocation.strategyId) ||
            !allocation.maxNotional.isFinite ||
            !allocation.maxSingleOrderNotional.isFinite ||
            allocation.maxNotional < 0 ||
            allocation.maxSingleOrderNotional < 0) {
          throw const FormatException('배분 형식 오류');
        }
      }
    }
    final ids = (json['decided_ids'] as List).cast<String>();
    if (ids.toSet().length != ids.length || ids.any((id) => id.isEmpty)) {
      throw const FormatException('결정 ID 형식 오류');
    }
    for (final plan in [...history, if (current != null) _parsePlan(current)]) {
      if (plan.verdict != AllocationVerdict.proposed &&
          !ids.contains(plan.planId)) {
        throw const FormatException('결정 이력과 ID가 일치하지 않습니다.');
      }
    }
    return json;
  }

  static AllocationPlan _parsePlan(Object? value) {
    final json = (value as Map).cast<String, dynamic>();
    final plan = AllocationPlan.fromJson(json);
    if (plan.planId.isEmpty ||
        plan.inputsHash.isEmpty ||
        !AllocationVerdict.values.any((v) => v.name == json['verdict'])) {
      throw const FormatException('배분 결정 형식 오류');
    }
    return plan;
  }

  Future<Map<String, dynamic>> _legacyPolicy() async {
    final current = await JsonStore.readParsedStrict(
      await AppPaths.bigloopPlanCurrentFile(brokerScope: brokerScope),
      _parsePlan,
    );
    final history =
        await JsonStore.readListStrict(
          await AppPaths.bigloopPlanHistoryFile(brokerScope: brokerScope),
        ) ??
        [];
    final adjustments =
        await JsonStore.readListStrict(
          await AppPaths.bigloopCapitalAdjustmentsFile(
            brokerScope: brokerScope,
          ),
        ) ??
        [];
    final allocations = await JsonStore.readListStrict(
      await AppPaths.strategyAllocationsFile(brokerScope: brokerScope),
    );
    return validatePolicy({
      'schema_version': 1,
      'revision': 1,
      'current': current?.toJson(),
      'history': history,
      'adjustments': adjustments,
      'allocations': allocations,
      'decided_ids': {
        for (final value in history)
          if (_parsePlan(value).verdict != AllocationVerdict.proposed)
            _parsePlan(value).planId,
        if (current != null && current.verdict != AllocationVerdict.proposed)
          current.planId,
      }.toList(),
    });
  }

  Future<T> _updatePolicy<T>(
    Future<T> Function(Map<String, dynamic>) update,
  ) async {
    if (await documents?.isScoped ?? false) {
      return documents!.update('bigloop', (policy) async {
        validatePolicy(policy);
        final result = await update(policy);
        policy['revision'] = (policy['revision'] as int) + 1;
        validatePolicy(policy);
        return result;
      }, initial: emptyPolicy);
    }
    final path = await AppPaths.bigloopPolicyFile(brokerScope: brokerScope);
    return _serialized(path, () async {
      final policy = await _loadPolicy() ?? await _legacyPolicy();
      final result = await update(policy);
      policy['revision'] = (policy['revision'] as int) + 1;
      validatePolicy(policy);
      await (policyWriter ?? JsonStore.write)(path, policy);
      return result;
    });
  }

  Future<List<StrategyAllocation>?> loadPolicyAllocations() async {
    final policy =
        await _loadPolicy() ??
        ((await documents?.isScoped ?? false) ? emptyPolicy() : null);
    final raw = policy?['allocations'] as List?;
    if (policy == null) return null;
    return (raw ?? [])
        .map(
          (e) =>
              StrategyAllocation.fromJson((e as Map).cast<String, dynamic>()),
        )
        .toList();
  }

  Future<void> savePolicyAllocations(List<StrategyAllocation> allocations) =>
      _updatePolicy((policy) async {
        policy['allocations'] = allocations
            .map(enforceStrategyAllocationSafety)
            .map((a) => a.toJson())
            .toList();
      });

  /// One serialized, atomic generation: no intermediate approved-only state.
  /// The callback rechecks the active account/HALT immediately before commit.
  Future<AllocationPlan> commitDecision({
    required AllocationPlan plan,
    required AllocationVerdict verdict,
    required DateTime now,
    required List<StrategyAllocation> expectedAllocations,
    required Future<void> Function() validateContext,
  }) => _updatePolicy((policy) async {
    if (plan.verdict != AllocationVerdict.proposed ||
        (policy['decided_ids'] as List).contains(plan.planId) ||
        (verdict != AllocationVerdict.approved &&
            verdict != AllocationVerdict.rejected)) {
      throw const BusinessError('이미 결정된 제안입니다. 새 제안을 확인하세요.');
    }
    final history = (policy['history'] as List).map(_parsePlan).toList();
    final current = policy['current'] == null
        ? null
        : _parsePlan(policy['current']);
    final approvals = [
      ...history,
      if (current?.verdict == AllocationVerdict.approved) current!,
    ];
    if (verdict == AllocationVerdict.approved) {
      final raw = policy['allocations'] as List?;
      if (raw != null) {
        final expected = {
          for (final a in expectedAllocations) a.strategyId: a.toJson(),
        };
        for (final value in raw) {
          final allocation = StrategyAllocation.fromJson(
            (value as Map).cast<String, dynamic>(),
          );
          if (!const DeepCollectionEquality().equals(
            expected[allocation.strategyId],
            allocation.toJson(),
          )) {
            throw const BusinessError('배분이 변경되었습니다. 새 제안을 확인하세요.');
          }
        }
      }
      final lastApproval = approvals
          .where((p) => p.verdict == AllocationVerdict.approved)
          .map((p) => p.decidedAt)
          .whereType<DateTime>()
          .fold<DateTime?>(
            null,
            (latest, date) =>
                latest == null || date.isAfter(latest) ? date : latest,
          );
      final check = canApprove(
        plan: plan,
        recomputedInputsHash: plan.inputsHash,
        lastApprovedAt: lastApproval,
        now: now,
      );
      if (check is ApprovalDenied) throw BusinessError(check.reason);
    }
    final decided = markDecided(plan, verdict: verdict, decidedAt: now);
    if (verdict == AllocationVerdict.approved) {
      policy['current'] = decided.toJson();
      policy['allocations'] = applyPlanToAllocations(
        decided,
        expectedAllocations,
      ).map(enforceStrategyAllocationSafety).map((a) => a.toJson()).toList();
      final adjustments = policy['adjustments'] as List;
      for (final allocation in decided.allocations) {
        if (!dongpaFamilyStrategyIds.contains(allocation.strategyId) ||
            allocation.targetNotional <= 0) {
          continue;
        }
        adjustments.add(
          DongpaCapitalAdjustment(
            id: '${decided.planId}-${allocation.strategyId}',
            effectiveFrom: now,
            targetCapital: allocation.targetNotional,
            strategyId: allocation.strategyId,
          ).toJson(),
        );
      }
    }
    if (verdict == AllocationVerdict.rejected) {
      final approved = approvals
          .where(
            (p) =>
                p.verdict == AllocationVerdict.approved && p.decidedAt != null,
          )
          .fold<AllocationPlan?>(
            null,
            (latest, p) =>
                latest == null || p.decidedAt!.isAfter(latest.decidedAt!)
                ? p
                : latest,
          );
      policy['current'] = approved?.toJson();
    }
    final nextHistory = [...history, decided];
    policy['history'] = nextHistory
        .skip(
          (nextHistory.length - maxHistoryEntries).clamp(0, nextHistory.length),
        )
        .map((p) => p.toJson())
        .toList();
    (policy['decided_ids'] as List).add(plan.planId);
    await validateContext();
    return decided;
  });

  // ---- 다이얼(REQ-001/002) ----

  /// 로드값이 없거나 손상되었으면 null을 반환한다 — 기본값(30) 적용은 호출자
  /// 몫이다. `updatedBy != 'user'`인 파일은 [AggressivenessDial.parse]가 거부하는
  /// 것과 동일하게 손상으로 간주해 null을 반환한다(격리는 JsonStore.read가 처리).
  Future<AggressivenessDial?> loadDial() async {
    final path = await AppPaths.bigloopDialFile(brokerScope: brokerScope);
    return JsonStore.readParsed(
      path,
      (json) => AggressivenessDial.parse(json).dial,
    );
  }

  /// 저장은 항상 updatedBy 'user'를 강제한다(REQ-002 — 사람 전용 쓰기).
  Future<void> saveDial(AggressivenessDial dial) async {
    final path = await AppPaths.bigloopDialFile(brokerScope: brokerScope);
    final forced = AggressivenessDial(
      value: dial.value.clamp(0, 100),
      updatedAt: dial.updatedAt,
      updatedBy: 'user',
    );
    await JsonStore.write(path, forced.toJson());
  }

  // ---- 다이얼 변경 이력(append-only, 최근 50건 롤링) ----

  static const int maxDialHistoryEntries = 50;

  Future<void> appendDialHistory(DialChangeRecord record) async {
    final path = await AppPaths.bigloopDialHistoryFile(
      brokerScope: brokerScope,
    );
    return _serialized(path, () async {
      final raw = await JsonStore.readList(path) ?? const [];
      final history = raw
          .whereType<Map>()
          .map((m) => DialChangeRecord.fromJson(m.cast<String, dynamic>()))
          .toList();
      history.add(record);
      final trimmed = history.length > maxDialHistoryEntries
          ? history.sublist(history.length - maxDialHistoryEntries)
          : history;
      await JsonStore.write(path, trimmed.map((e) => e.toJson()).toList());
    });
  }

  Future<List<DialChangeRecord>> loadDialHistory() async {
    final path = await AppPaths.bigloopDialHistoryFile(
      brokerScope: brokerScope,
    );
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((m) => DialChangeRecord.fromJson(m.cast<String, dynamic>()))
        .toList(growable: false);
  }

  // ---- 큰루프 활성 토글(REQ-057) ----

  /// 파일 없음/손상 = false(비활성이 안전 기본).
  Future<bool> loadEnabled() async {
    final path = await AppPaths.bigloopEnabledFile(brokerScope: brokerScope);
    final raw = await JsonStore.read(path);
    if (raw == null) return false;
    return raw['enabled'] as bool? ?? false;
  }

  Future<void> saveEnabled(bool enabled) async {
    final path = await AppPaths.bigloopEnabledFile(brokerScope: brokerScope);
    await JsonStore.write(path, {'enabled': enabled});
  }

  // ---- 리스크 예산(REQ-003) ----

  Future<List<RiskBudget>> loadRiskBudgets() async {
    final path = await AppPaths.bigloopRiskBudgetsFile(
      brokerScope: brokerScope,
    );
    final raw = await JsonStore.readListStrict(path);
    if (raw == null || raw.isEmpty) return _defaults();
    final loaded = <RiskBudget>[];
    for (final row in raw) {
      if (row is! Map<String, dynamic> ||
          row['strategy_id'] is! String ||
          row['budget'] is! num ||
          (row['tilt_enabled'] != null && row['tilt_enabled'] is! bool)) {
        throw const BusinessError('저장된 위험 예산 항목을 읽을 수 없습니다. 예산 설정을 확인하세요.');
      }
      loaded.add(RiskBudget.fromJson(row));
    }
    return _renormalized(loaded);
  }

  /// 위험 루프 예산 합을 1.0으로 재정규화해 저장한다(REQ-003). 유효한 예산의 합이 0이면
  /// 기본 예산으로 대체한다.
  Future<void> saveRiskBudgets(List<RiskBudget> budgets) async {
    final path = await AppPaths.bigloopRiskBudgetsFile(
      brokerScope: brokerScope,
    );
    final normalized = budgets.isEmpty
        ? await _defaults()
        : await _renormalized(budgets);
    await JsonStore.write(path, normalized.map((b) => b.toJson()).toList());
  }

  Future<List<RiskBudget>> _renormalized(List<RiskBudget> budgets) async {
    final problem = riskBudgetProblem(budgets);
    if (problem != null) throw BusinessError(problem);
    final sum = budgets.fold<double>(0.0, (s, b) => s + b.budget);
    if (sum == 0) return _defaults();
    return budgets
        .map(
          (b) => RiskBudget(
            strategyId: b.strategyId,
            budget: b.budget / sum,
            tiltEnabled: b.tiltEnabled,
          ),
        )
        .toList(growable: false);
  }

  // ---- 현재 플랜 ----

  Future<AllocationPlan?> loadCurrentPlan() async {
    final policy =
        await _loadPolicy() ??
        ((await documents?.isScoped ?? false) ? emptyPolicy() : null);
    if (policy != null) {
      return policy['current'] == null ? null : _parsePlan(policy['current']);
    }
    final path = await AppPaths.bigloopPlanCurrentFile(
      brokerScope: brokerScope,
    );
    return JsonStore.readParsed(path, AllocationPlan.fromJson);
  }

  Future<void> saveCurrentPlan(AllocationPlan? plan) =>
      _updatePolicy((policy) async {
        policy['current'] = plan?.toJson();
        if (plan != null &&
            plan.verdict != AllocationVerdict.proposed &&
            !(policy['decided_ids'] as List).contains(plan.planId)) {
          (policy['decided_ids'] as List).add(plan.planId);
        }
      });

  // ---- 플랜 이력(append-only, 최근 200건 롤링) ----

  static const int maxHistoryEntries = 200;

  Future<void> appendPlanHistory(AllocationPlan plan) =>
      _updatePolicy((policy) async {
        final history = policy['history'] as List;
        history.add(plan.toJson());
        if (history.length > maxHistoryEntries) {
          history.removeRange(0, history.length - maxHistoryEntries);
        }
        if (plan.verdict != AllocationVerdict.proposed &&
            !(policy['decided_ids'] as List).contains(plan.planId)) {
          (policy['decided_ids'] as List).add(plan.planId);
        }
      });

  Future<List<AllocationPlan>> loadPlanHistory() async {
    final policy =
        await _loadPolicy() ??
        ((await documents?.isScoped ?? false) ? emptyPolicy() : null);
    if (policy != null) {
      return (policy['history'] as List).map(_parsePlan).toList();
    }
    final path = await AppPaths.bigloopPlanHistoryFile(
      brokerScope: brokerScope,
    );
    return _loadHistoryAt(path);
  }

  Future<List<AllocationPlan>> _loadHistoryAt(String path) async {
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((m) => AllocationPlan.fromJson(m.cast<String, dynamic>()))
        .toList(growable: false);
  }

  // ---- 동파 자본 조정 (REQ-058, append-only) ----

  /// 승인 플랜의 dongpa 몫을 자본 조정으로 기록한다. 같은 planId(id)가 이미
  /// 있으면 중복 추가하지 않는다(승인 재시도 멱등성).
  Future<void> appendCapitalAdjustment(DongpaCapitalAdjustment adj) =>
      _updatePolicy((policy) async {
        final items = policy['adjustments'] as List;
        if (items.any((item) => (item as Map)['id'] == adj.id)) return;
        items.add(adj.toJson());
      });

  Future<List<DongpaCapitalAdjustment>> loadCapitalAdjustments() async {
    final policy =
        await _loadPolicy() ??
        ((await documents?.isScoped ?? false) ? emptyPolicy() : null);
    if (policy != null) {
      return (policy['adjustments'] as List)
          .map(
            (e) => DongpaCapitalAdjustment.fromJson(
              (e as Map).cast<String, dynamic>(),
            ),
          )
          .toList();
    }
    final path = await AppPaths.bigloopCapitalAdjustmentsFile(
      brokerScope: brokerScope,
    );
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((m) => DongpaCapitalAdjustment.fromJson(m.cast<String, dynamic>()))
        .toList(growable: false);
  }

  // ---- DrawdownGate 상태 ----

  Future<DrawdownGateState?> loadDrawdownState() async {
    final path = await AppPaths.bigloopDrawdownStateFile(
      brokerScope: brokerScope,
    );
    if (await documents?.isScoped ?? false) {
      final value = await documents!.read('drawdown');
      return value == null ? null : DrawdownGateRecord.fromJson(value).state;
    }
    return JsonStore.readParsedStrict(path, DrawdownGateState.fromJson);
  }

  Future<void> saveDrawdownState(DrawdownGateState state) async {
    final path = await AppPaths.bigloopDrawdownStateFile(
      brokerScope: brokerScope,
    );
    if (await documents?.isScoped ?? false) {
      await documents!.write(
        'drawdown',
        DrawdownGateRecord(state: state).toJson(),
      );
      return;
    }
    await JsonStore.write(path, state.toJson());
  }

  // ---- DrawdownGate 레코드(상태 + 마지막 적용일, §16 P3) ----

  /// [loadDrawdownState]/[saveDrawdownState]는 하위호환을 위해 그대로 둔다
  /// (다른 곳에서 이미 state만 사용). 이 메서드들은 나란히 저장되는
  /// lastAdvancedDate를 포함한 레코드 전체를 다룬다.
  /// Serialize observation → transition → save. A second observer cannot
  /// overwrite a stricter gate or the higher peak from an earlier observation.
  Future<DrawdownGateRecord> observeDrawdown(
    double assets,
    DateTime now,
  ) async {
    DrawdownGateRecord next(DrawdownGateRecord? previous) {
      if (!assets.isFinite || assets <= 0) {
        throw const BusinessError('유효한 자산 관측이 필요합니다.');
      }
      final prev =
          previous ??
          DrawdownGateRecord(state: DrawdownGateState.initial(assets));
      return DrawdownGateRecord(
        state: advanceOncePerDay(
          prev: prev.state,
          totalAssets: assets,
          operatingDate: now,
          lastAdvancedDate: prev.lastAdvancedDate,
        ),
        lastAdvancedDate: DateTime(now.year, now.month, now.day),
      );
    }

    if (await documents?.isScoped ?? false) {
      return documents!.update(
        'drawdown',
        (value) async {
          final result = next(DrawdownGateRecord.fromJson(value));
          value
            ..clear()
            ..addAll(result.toJson());
          return result;
        },
        initial: () => DrawdownGateRecord(
          state: DrawdownGateState.initial(assets),
        ).toJson(),
      );
    }
    return _serialized('drawdown:${brokerScope ?? 'kis'}', () async {
      final result = next(await loadDrawdownRecord());
      await saveDrawdownRecord(result);
      return result;
    });
  }

  Future<DrawdownGateRecord?> loadDrawdownRecord() async {
    final path = await AppPaths.bigloopDrawdownStateFile(
      brokerScope: brokerScope,
    );
    if (await documents?.isScoped ?? false) {
      final value = await documents!.read('drawdown');
      return value == null ? null : DrawdownGateRecord.fromJson(value);
    }
    return JsonStore.readParsedStrict(path, DrawdownGateRecord.fromJson);
  }

  Future<void> saveDrawdownRecord(DrawdownGateRecord record) async {
    final path = await AppPaths.bigloopDrawdownStateFile(
      brokerScope: brokerScope,
    );
    if (await documents?.isScoped ?? false) {
      await documents!.write('drawdown', record.toJson());
      return;
    }
    await JsonStore.write(path, record.toJson());
  }

  // ---- 성과 통계(§11, REQ-080~084) ----

  /// 손상 파일 → 빈 맵(REQ-084 — 시드 σ 폴백·틸트 자동 중립으로 자연 수렴).
  Future<Map<String, StrategyPerformanceStats>> loadPerfStats() async {
    // Legacy statistics are simulated. Never calibrate live allocation with them.
    if ((await documents?.scope())?.environment == 'live') return {};
    final path = await AppPaths.bigloopPerfStatsFile(brokerScope: brokerScope);
    final raw = await JsonStore.read(path);
    if (raw == null) return {};
    final result = <String, StrategyPerformanceStats>{};
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      try {
        result[entry.key] = StrategyPerformanceStats.fromJson(
          value.cast<String, dynamic>(),
        );
      } catch (_) {
        // 개별 전략 항목 손상은 그 전략만 건너뛴다.
      }
    }
    return result;
  }

  Future<void> savePerfStats(
    Map<String, StrategyPerformanceStats> stats,
  ) async {
    if ((await documents?.scope())?.environment == 'live') return;
    final path = await AppPaths.bigloopPerfStatsFile(brokerScope: brokerScope);
    await JsonStore.write(path, {
      for (final entry in stats.entries) entry.key: entry.value.toJson(),
    });
  }
}

/// §5.5 기본 리스크 예산(위험 루프만, 합 1.0). `defaultRiskBudgets`
/// (allocation_policy.dart)를 그대로 따른다, tiltEnabled 전부 false.
List<RiskBudget> defaultRiskBudgetList() => [
  for (final entry in defaultRiskBudgets.entries)
    RiskBudget(strategyId: entry.key, budget: entry.value, tiltEnabled: false),
];
