import '../../domain/regime/regime_models.dart';
import '../../domain/regime/regime_policy.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// 확정 레짐 1건 (히스테리시스 연속성 판정용).
class ConfirmedRegimeRecord {
  const ConfirmedRegimeRecord({
    required this.date,
    required this.level,
    required this.bullScore,
    required this.bearScore,
  });

  final DateTime date;
  final RegimeLevel level;
  final double bullScore;
  final double bearScore;

  Map<String, dynamic> toJson() => {
    'date': date.toIso8601String(),
    'level': level.name,
    'bull_score': bullScore,
    'bear_score': bearScore,
  };

  factory ConfirmedRegimeRecord.fromJson(Map<String, dynamic> j) =>
      ConfirmedRegimeRecord(
        date:
            DateTime.tryParse(j['date'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        level: _levelByName(j['level'] as String?),
        bullScore: (j['bull_score'] as num?)?.toDouble() ?? 0.0,
        bearScore: (j['bear_score'] as num?)?.toDouble() ?? 0.0,
      );
}

/// 마지막으로 적용된 레짐 조정 override + 적용 시각. RiskGate 주당 재변경
/// 스로틀(M1)의 lastApplied/lastAppliedAt 입력으로 쓰인다.
class AppliedOverrideRecord {
  const AppliedOverrideRecord({required this.override, this.appliedAt});

  final DongpaParamOverride override;
  final DateTime? appliedAt;
}

/// 승인/거부 감사 레코드 (append-only).
class RegimeAuditRecord {
  const RegimeAuditRecord({
    required this.ts,
    required this.decisionJson,
    required this.overrideJson,
    required this.verdict,
    required this.reason,
    required this.appliedBy,
  });

  final DateTime ts;
  final Map<String, dynamic>? decisionJson;
  final Map<String, dynamic>? overrideJson;

  /// 'approved' | 'rejected' | 'proposed' 등.
  final String verdict;
  final String reason;

  /// 'system' | 'user' 등.
  final String appliedBy;

  Map<String, dynamic> toJson() => {
    'ts': ts.toIso8601String(),
    'decision_json': decisionJson,
    'override_json': overrideJson,
    'verdict': verdict,
    'reason': reason,
    'applied_by': appliedBy,
  };

  factory RegimeAuditRecord.fromJson(Map<String, dynamic> j) =>
      RegimeAuditRecord(
        ts:
            DateTime.tryParse(j['ts'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        decisionJson: (j['decision_json'] as Map?)?.cast<String, dynamic>(),
        overrideJson: (j['override_json'] as Map?)?.cast<String, dynamic>(),
        verdict: j['verdict'] as String? ?? '',
        reason: j['reason'] as String? ?? '',
        appliedBy: j['applied_by'] as String? ?? '',
      );
}

/// 레짐 정책·확정 이력·감사 로그의 전역(broker 무관) 영속 저장소.
/// json_store 패턴을 따른다.
class RegimeStore {
  const RegimeStore();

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

  Future<RegimePolicy> loadPolicy() async {
    final path = await AppPaths.regimePolicyFile();
    final raw = await JsonStore.read(path);
    if (raw == null) return RegimePolicy.defaults();
    return RegimePolicy.fromJson(raw);
  }

  Future<void> savePolicy(RegimePolicy policy) async {
    final path = await AppPaths.regimePolicyFile();
    await JsonStore.write(path, policy.toJson());
  }

  Future<List<ConfirmedRegimeRecord>> loadHistory() async {
    final path = await AppPaths.regimeHistoryFile();
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((m) => ConfirmedRegimeRecord.fromJson(m.cast<String, dynamic>()))
        .toList(growable: false);
  }

  /// 확정 이력에 하루 1건을 멱등 append한다. 같은 **달력 날짜**의 레코드가 이미
  /// 있으면 교체한다 — regimeDecisionProvider가 매 재계산마다 오늘의 raw 레벨을
  /// 기록해도 하루에 한 항목만 쌓이도록(중복 방지) 하기 위함이다(H1).
  Future<void> appendConfirmed(ConfirmedRegimeRecord record) async {
    final path = await AppPaths.regimeHistoryFile();
    return _serialized(path, () async {
      final history = await loadHistory();
      final key = _dayKey(record.date);
      final next = history.where((r) => _dayKey(r.date) != key).toList()
        ..add(record)
        ..sort((a, b) => a.date.compareTo(b.date));
      await JsonStore.write(path, next.map((e) => e.toJson()).toList());
    });
  }

  Future<ConfirmedRegimeRecord?> latestConfirmed() async {
    final history = await loadHistory();
    if (history.isEmpty) return null;
    return history.reduce((a, b) => b.date.isAfter(a.date) ? b : a);
  }

  Future<void> appendAudit(RegimeAuditRecord record) async {
    final path = await AppPaths.regimeAuditFile();
    return _serialized(path, () async {
      final existing = await _loadAudit();
      final next = [...existing, record];
      await JsonStore.write(path, next.map((e) => e.toJson()).toList());
    });
  }

  /// 최근 [count]건 감사 레코드 (오래된 것 → 최신 순).
  Future<List<RegimeAuditRecord>> loadRecent(int count) async {
    final all = await _loadAudit();
    if (count <= 0 || all.length <= count) return all;
    return all.sublist(all.length - count);
  }

  /// 사용자가 confirm(L2)해 현재 적용 중인 override를 읽는다. 없으면 null.
  Future<DongpaParamOverride?> loadActiveOverride() async {
    final path = await AppPaths.regimeActiveOverrideFile();
    final raw = await JsonStore.read(path);
    if (raw == null) return null;
    return DongpaParamOverride.fromJson(raw);
  }

  /// 적용 중 override를 영속화한다(재시작 후에도 유지).
  Future<void> saveActiveOverride(DongpaParamOverride override) async {
    final path = await AppPaths.regimeActiveOverrideFile();
    await JsonStore.write(path, override.toJson());
  }

  /// 적용 중 override를 해제(파일 삭제)한다. lastApplied 마커는 지우지 않는다 —
  /// 주당 재변경 스로틀이 해제 후 재적용에도 작동해야 하기 때문(M1).
  Future<void> clearActiveOverride() async {
    final path = await AppPaths.regimeActiveOverrideFile();
    await JsonStore.delete(path);
  }

  /// 마지막 적용 override + 적용 시각을 영속화한다. 활성 override와 별도 파일이며
  /// release로 지워지지 않는다 — RiskGate의 주당 재변경 스로틀(M1) 근거로 쓰인다.
  Future<void> saveLastApplied(
    DongpaParamOverride override,
    DateTime appliedAt,
  ) async {
    final path = await AppPaths.regimeLastAppliedFile();
    await JsonStore.write(path, {
      'override': override.toJson(),
      'applied_at': appliedAt.toIso8601String(),
    });
  }

  /// 마지막 적용 override + 적용 시각을 읽는다. 없으면 null.
  Future<AppliedOverrideRecord?> loadLastApplied() async {
    final path = await AppPaths.regimeLastAppliedFile();
    final raw = await JsonStore.read(path);
    if (raw == null) return null;
    final overrideJson = (raw['override'] as Map?)?.cast<String, dynamic>();
    if (overrideJson == null) return null;
    return AppliedOverrideRecord(
      override: DongpaParamOverride.fromJson(overrideJson),
      appliedAt: DateTime.tryParse(raw['applied_at'] as String? ?? ''),
    );
  }

  Future<List<RegimeAuditRecord>> _loadAudit() async {
    final path = await AppPaths.regimeAuditFile();
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((m) => RegimeAuditRecord.fromJson(m.cast<String, dynamic>()))
        .toList(growable: false);
  }
}

/// 달력 날짜(시각 무시) 정규화 키. 확정 이력의 하루 1건 멱등 판정용.
DateTime _dayKey(DateTime d) => DateTime.utc(d.year, d.month, d.day);

RegimeLevel _levelByName(String? name) {
  if (name == null) return RegimeLevel.neutral;
  for (final v in RegimeLevel.values) {
    if (v.name == name) return v;
  }
  return RegimeLevel.neutral;
}
