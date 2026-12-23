import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AppPaths {
  AppPaths._();

  static Future<String> appDataDir() async {
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  static Future<String> kisConfigFile() async {
    return p.join(await appDataDir(), 'kis_config.json');
  }

  static Future<String> kiwoomConfigFile() async {
    return p.join(await appDataDir(), 'kiwoom_config.json');
  }

  /// [brokerScope]는 BrokerId.storageKey('kis' | 'kiwoom')다. `kis` 또는 null은
  /// 기존(레거시) 파일명을 그대로 사용해 KIS 데이터를 100% 그대로 읽는다 —
  /// 다른 스코프만 파일명에 접미사를 붙여 계좌별로 분리 저장한다.
  static Future<String> dongpaConfigFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('dongpa_config', brokerScope),
    );
  }

  /// 동파 V2 설정·현금 조정 감사 원장. V1 설정과 완전히 다른
  /// 파일을 사용하며 동일하게 브로커별로 분리한다.
  static Future<String> dongpaV2ConfigFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('dongpa_v2_config', brokerScope),
    );
  }

  static Future<String> notificationSettingsFile() async {
    return p.join(await appDataDir(), 'notification_settings.json');
  }

  static Future<String> dongpaDbFile() async {
    return p.join(await appDataDir(), 'dongpa_db.json');
  }

  /// 동파법 TQQQ(위험 슬리브 다변화) 설정 파일.
  /// V1과 완전히 다른 파일을 사용하며 동일하게 브로커별로 분리한다.
  static Future<String> dongpaTqqqConfigFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('dongpa_tqqq_config', brokerScope),
    );
  }

  /// 동파법 TQQQ 가격 캐시. dongpaDbFile과 동일하게 브로커 무관 전역 파일이다.
  static Future<String> dongpaTqqqDbFile() async {
    return p.join(await appDataDir(), 'dongpa_tqqq_db.json');
  }

  /// 동파 집행예외(자전가드 buySkipped·수동 sellMissed, ADR-0008) append-only
  /// 원장 파일. 재시뮬레이션 재현성의 입력이므로 사용자 명시 정정 외에는
  /// 삭제하지 않는다. [brokerScope]는 다른 영속 파일과 동일 규칙 —
  /// `kis`/null은 접미사 없음.
  static Future<String> dongpaExecutionExceptionsFile({
    String? brokerScope,
  }) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('dongpa_execution_exceptions', brokerScope),
    );
  }

  /// 자전가드(KIS Self-Trade Guard, ADR-0008) 설정 파일. 기본값 전부 OFF.
  /// [brokerScope]는 다른 영속 파일과 동일 규칙 — `kis`/null은 접미사 없음.
  static Future<String> kisSelfTradeGuardFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('kis_self_trade_guard', brokerScope),
    );
  }

  static Future<String> nyseCalendarFile() async {
    return p.join(await appDataDir(), 'nyse_calendar.json');
  }

  static Future<String> symbolConfigsFile() async {
    return p.join(await appDataDir(), 'symbol_configs.json');
  }

  static Future<String> symbolPositionsFile() async {
    return p.join(await appDataDir(), 'symbol_positions.json');
  }

  static Future<String> strategyAllocationsFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('strategy_allocations', brokerScope),
    );
  }

  static Future<String> strategyRunStatesFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('strategy_run_states', brokerScope),
    );
  }

  static Future<String> formulaRoutePolicyFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('formula_route_policy', brokerScope),
    );
  }

  static Future<String> mockSubmitHistoryFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('mock_submit_history', brokerScope),
    );
  }

  /// `kis`/null 스코프는 기존 파일명(`$base.json`)을 그대로 반환해 리팩터 이전
  /// KIS 데이터를 손실 없이 읽도록 한다. 그 외 스코프만 `${base}_$scope.json`로
  /// 분리한다.
  static String _scopedFileName(String base, String? brokerScope) {
    if (brokerScope == null || brokerScope == 'kis') return '$base.json';
    return '${base}_$brokerScope.json';
  }

  static Future<String> liveGateFile() async {
    return p.join(await appDataDir(), 'live_gate.json');
  }

  /// 레짐 정책·확정 이력·감사 로그는 브로커 무관 전역 파일로 저장한다
  /// (큰 루프 판단은 계좌가 아니라 시장 상태에 대한 것이므로).
  static Future<String> regimePolicyFile() async {
    return p.join(await appDataDir(), 'regime_policy.json');
  }

  static Future<String> regimeHistoryFile() async {
    return p.join(await appDataDir(), 'regime_history.json');
  }

  static Future<String> regimeAuditFile() async {
    return p.join(await appDataDir(), 'regime_audit.json');
  }

  /// 사용자가 confirm(L2)해 적용 중인 레짐 조정 override의 영속 파일. 재시작
  /// 후에도 effective config에 반영되도록 단일 override(또는 없음)를 보관한다.
  /// 레짐 판단과 마찬가지로 브로커 무관 전역 파일이다.
  static Future<String> regimeActiveOverrideFile() async {
    return p.join(await appDataDir(), 'regime_active_override.json');
  }

  /// 마지막으로 적용된 레짐 조정 override + 적용 시각의 영속 마커. 활성 override와
  /// 달리 조정 해제(release) 시에도 지워지지 않는다 — RiskGate의 주당 재변경
  /// 스로틀(7일 내 재적용 금지)이 해제 후 재적용에도 작동해야 하기 때문이다.
  static Future<String> regimeLastAppliedFile() async {
    return p.join(await appDataDir(), 'regime_last_applied.json');
  }

  static Future<String> operationAuditExportFile() async {
    final dir = await getTemporaryDirectory();
    return p.join(
      dir.path,
      'operation-audit-${DateTime.now().microsecondsSinceEpoch}.json',
    );
  }

  static Future<String> dbFile() async {
    return p.join(await appDataDir(), 'trade_bot.db');
  }

  /// 페이퍼트레이딩(모듈 E: PaperSession) 가상 지갑·주문큐·체결이력 파일.
  /// [brokerScope]는 다른 영속 파일과 동일 규칙 — `kis`/null은 접미사 없음.
  static Future<String> paperSessionFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('paper_session', brokerScope),
    );
  }

  /// Performance 일별 스냅샷(모듈 F 일부) 파일. [brokerScope]는 다른
  /// 영속 파일과 동일 규칙 — `kis`/null은 접미사 없음.
  static Future<String> dailyPerformanceFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('daily_performance', brokerScope),
    );
  }

  /// Protections 서킷브레이커(모듈 C) 설정 파일. [brokerScope]는 다른
  /// 영속 파일과 동일 규칙 — `kis`/null은 접미사 없음.
  static Future<String> protectionSettingsFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('protection_settings', brokerScope),
    );
  }

  /// 돌파매매(작은 루프 #2) 엔진 설정 파일. 동파 config와 마찬가지로 계좌별로
  /// 분리 저장한다 — [brokerScope]는 다른 영속 파일과 동일 규칙(`kis`/null은
  /// 접미사 없음). 동파 설정과 별도 파일이라 어느 쪽도 서로 덮어쓰지 않는다.
  static Future<String> breakoutConfigFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('breakout_config', brokerScope),
    );
  }

  /// 세션 타임라인 일일 체크리스트(모듈 F) 완료 상태 파일. [brokerScope]는
  /// 다른 영속 파일과 동일 규칙 — `kis`/null은 접미사 없음.
  static Future<String> sessionChecklistFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('session_checklist', brokerScope),
    );
  }

  /// 실경로 주문 생명주기(모듈 F) 추적 기록 파일 — 최근 N건의 TrackedOrder
  /// 전이 이력을 감사 목적으로 보관한다. [brokerScope]는 다른 영속 파일과
  /// 동일 규칙(`kis`/null은 접미사 없음).
  static Future<String> trackedOrdersFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('tracked_orders', brokerScope),
    );
  }

  /// 시즌 회고(모듈 G) 리스트 파일. [brokerScope]는 다른 영속 파일과 동일
  /// 규칙 — `kis`/null은 접미사 없음.
  static Future<String> reflectionFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('season_reflections', brokerScope),
    );
  }

  /// 백테스트 랩(모듈 D) 실행 기록 파일. series(에쿼티/트레이드)는 담지 않고
  /// 파라미터·통계 요약만 최근 N건 보관한다 — 브로커 무관 전역 파일(계좌
  /// 개념이 아니라 리플레이 실험 기록이므로).
  static Future<String> backtestRunHistoryFile() async {
    return p.join(await appDataDir(), 'backtest_run_history.json');
  }

  /// 백테스트 편도 체결비용 보정용 실체결 관측(브로커별 최근 200건).
  static Future<String> executionCostObservationsFile({
    String? brokerScope,
  }) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('execution_cost_observations', brokerScope),
    );
  }

  /// 보안 UX(화면 보호·앱 잠금) 설정 파일. 브로커 무관 전역 파일.
  static Future<String> securitySettingsFile() async {
    return p.join(await appDataDir(), 'security_settings.json');
  }

  /// 재시작 대사(reconciliation)가 이미 표면화한 브로커 항목 키 목록 파일.
  /// 같은 미기록 체결로 HALT가 반복 트립되지 않게 한다. [brokerScope]는 다른
  /// 영속 파일과 동일 규칙(`kis`/null은 접미사 없음).
  static Future<String> reconcileAckFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('reconcile_ack', brokerScope),
    );
  }

  /// 실주문 HALT 센티널 파일. 이 파일이 **존재하는 것 자체**가 전량 중단
  /// 신호다(내용은 진단 참고용). 브로커 무관 전역 파일 — 어떤 계좌든 실주문을
  /// 막는 최종 안전장치이므로 스코프를 나누지 않는다.
  static Future<String> haltFile() async {
    return p.join(await appDataDir(), 'HALT');
  }

  /// 큰루프(공격성 다이얼) 영속 파일. [brokerScope]는
  /// 다른 영속 파일과 동일 규칙 — `kis`/null은 접미사 없음(계좌별 자본 배분이므로
  /// strategy_allocations와 동일하게 브로커 스코프를 따른다).
  static Future<String> bigloopDialFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_dial', brokerScope),
    );
  }

  /// 승인 플랜이 동파 자본에 반영될 때 쌓이는 조정 기록(REQ-058, append-only).
  /// 재시뮬레이션 재현성의 입력이므로 삭제하지 않는다.
  static Future<String> bigloopCapitalAdjustmentsFile({
    String? brokerScope,
  }) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_capital_adjustments', brokerScope),
    );
  }

  static Future<String> bigloopRiskBudgetsFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_risk_budgets', brokerScope),
    );
  }

  /// 큰루프 활성/비활성 토글(REQ-057) 파일.
  static Future<String> bigloopEnabledFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_enabled', brokerScope),
    );
  }

  static Future<String> bigloopPlanCurrentFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_plan_current', brokerScope),
    );
  }

  /// Decision, allocation and deferred capital evidence share one atomic file.
  static Future<String> bigloopPolicyFile({String? brokerScope}) async => p
      .join(await appDataDir(), _scopedFileName('bigloop_policy', brokerScope));

  /// AllocationPlan 감사 이력(append-only, 최근 200건 롤링).
  static Future<String> bigloopPlanHistoryFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_plan_history', brokerScope),
    );
  }

  /// 다이얼 변경 이력(append-only, 최근 50건 롤링, 운용 탭 의사결정 타임라인용).
  static Future<String> bigloopDialHistoryFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_dial_history', brokerScope),
    );
  }

  static Future<String> bigloopDrawdownStateFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_drawdown_state', brokerScope),
    );
  }

  /// 전략별 성과·σ_i 이력 파일(§11, REQ-080~084).
  static Future<String> bigloopPerfStatsFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bigloop_perf_stats', brokerScope),
    );
  }

  /// 채권/현금 전환 루프(bond_sgov, §9.2) 설정 파일. 동파·돌파와 동일 관례 —
  /// [brokerScope]는 다른 영속 파일과 동일 규칙(`kis`/null은 접미사 없음).
  static Future<String> bondSgovConfigFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bond_sgov_config', brokerScope),
    );
  }

  /// bond_sgov 원장(append-only, REQ-066) 파일. [brokerScope]는 다른 영속
  /// 파일과 동일 규칙.
  static Future<String> bondSgovLedgerFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bond_sgov_ledger', brokerScope),
    );
  }

  /// bond_sgov 배당 리마인더(REQ-068) 상태 파일. [brokerScope]는 다른 영속
  /// 파일과 동일 규칙.
  static Future<String> bondSgovDividendReminderFile({
    String? brokerScope,
  }) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bond_sgov_dividend_reminder', brokerScope),
    );
  }

  /// SGOV 종가 캐시. 가격은 계좌 개념이 아니라 브로커 무관 전역 파일로
  /// 저장한다(`dongpa_db.json`과 동일 취급).
  static Future<String> bondSgovPriceCacheFile() async {
    return p.join(await appDataDir(), 'bond_sgov_price_cache.json');
  }

  /// 중기국채 전환 루프(bond_ief) 설정 파일. bond_sgov와 동일 관례.
  static Future<String> bondIefConfigFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bond_ief_config', brokerScope),
    );
  }

  /// bond_ief 원장(append-only) 파일. bond_sgov와 동일 관례.
  static Future<String> bondIefLedgerFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bond_ief_ledger', brokerScope),
    );
  }

  /// bond_ief 분배 리마인더 상태 파일. bond_sgov와 동일 관례.
  static Future<String> bondIefDividendReminderFile({
    String? brokerScope,
  }) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('bond_ief_dividend_reminder', brokerScope),
    );
  }

  /// IEF 종가 캐시. 브로커 무관 전역 파일.
  static Future<String> bondIefPriceCacheFile() async {
    return p.join(await appDataDir(), 'bond_ief_price_cache.json');
  }

  /// 금 전환 루프(gold_gld) 설정 파일. bond_sgov와 동일 관례.
  static Future<String> goldGldConfigFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('gold_gld_config', brokerScope),
    );
  }

  /// gold_gld 원장(append-only) 파일. GLD는 무배당이라 리마인더 파일은 없다.
  static Future<String> goldGldLedgerFile({String? brokerScope}) async {
    return p.join(
      await appDataDir(),
      _scopedFileName('gold_gld_ledger', brokerScope),
    );
  }

  /// GLD 종가 캐시. 브로커 무관 전역 파일.
  static Future<String> goldGldPriceCacheFile() async {
    return p.join(await appDataDir(), 'gold_gld_price_cache.json');
  }
}
