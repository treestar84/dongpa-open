import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _inventory = [
  _ExpectedSection(
    'Current Flutter app router shell',
    'lib/app.dart',
    'StatefulShellRoute.indexedStack',
  ),
  _ExpectedSection(
    'Current Flutter bottom navigation',
    'lib/presentation/shell/app_bottom_nav.dart',
    'NavigationBar',
  ),
  _ExpectedSection(
    'Current Flutter notification schedule sync',
    'lib/app.dart',
    '_NotificationScheduleSync',
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` body',
    'lib/presentation/today/today_tab.dart',
    '_TodayBody',
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `운영 단계`',
    'lib/presentation/today/today_tab.dart',
    "title: '운영 단계'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `자산 현황`',
    'lib/presentation/today/today_tab.dart',
    "title: '자산 현황'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `오늘의 주문`',
    'lib/presentation/today/today_tab.dart',
    "title: '오늘의 주문'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `브로커 체크리스트`',
    'lib/presentation/today/today_tab.dart',
    "title: '브로커 체크리스트'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `합산 주문 내역`',
    'lib/presentation/today/today_tab.dart',
    "title: '합산 주문 내역'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `브로커 준비 행`',
    'lib/presentation/today/today_tab.dart',
    "title: '브로커 준비 행'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `보유 포지션`',
    'lib/presentation/today/today_tab.dart',
    "title: '보유 포지션 (",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `전일 체결`',
    'lib/presentation/today/today_tab.dart',
    "title: '전일 체결'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `시즌 요약`',
    'lib/presentation/today/today_tab.dart',
    "title: '시즌\${summary.season} 요약'",
  ),
  _ExpectedSection(
    'Today checklist entry point',
    'lib/presentation/today/today_tab.dart',
    'const SessionChecklistCard()',
  ),
  _ExpectedSection(
    'Today checklist',
    'lib/presentation/today/session_checklist_card.dart',
    "title: '오늘 체크리스트'",
  ),
  _ExpectedSection(
    'Today attention',
    'lib/presentation/today/today_attention_card.dart',
    "title: '먼저 확인'",
  ),
  _ExpectedSection(
    'Today market schedule',
    'lib/presentation/today/session_schedule_card.dart',
    "ValueKey('today-session-schedule')",
  ),
  _ExpectedSection(
    'Today simulated performance',
    'lib/presentation/today/session_performance_card.dart',
    "title: 'SOXL 모의 성과'",
  ),
  _ExpectedSection(
    'Today offline rehearsal',
    'lib/presentation/today/rehearsal_page.dart',
    "title: const Text('15거래일 연습')",
  ),
  _ExpectedSection(
    'Current Flutter `DashboardTab` body',
    'lib/presentation/dashboard/dashboard_tab.dart',
    '_DashboardBody',
  ),
  _ExpectedSection(
    'Current Flutter `DashboardTab` section `요약 스트립`',
    'lib/presentation/dashboard/dashboard_tab.dart',
    '_SummaryStrip',
  ),
  _ExpectedSection(
    'Current Flutter `DashboardTab` section `자산 추이`',
    'lib/presentation/dashboard/dashboard_tab.dart',
    "title: '자산 추이'",
  ),
  _ExpectedSection(
    'Current Flutter `DashboardTab` section `SOXL 가격`',
    'lib/presentation/dashboard/dashboard_tab.dart',
    "title: 'SOXL 가격'",
  ),
  _ExpectedSection(
    'Current Flutter `DashboardTab` section `누적 통계`',
    'lib/presentation/dashboard/dashboard_tab.dart',
    "title: '누적 통계'",
  ),
  _ExpectedSection(
    'Current Flutter `DashboardTab` section `PNL 요약`',
    'lib/presentation/dashboard/dashboard_tab.dart',
    "title: 'PNL 요약'",
  ),
  _ExpectedSection(
    'Current Flutter `DashboardTab` section `운용 원장 요약`',
    'lib/presentation/dashboard/dashboard_tab.dart',
    "title: '운용 원장 요약'",
  ),
  _ExpectedSection(
    'Current Flutter `HistoryAuditTab` section `감사 요약`',
    'lib/presentation/history/history_audit_tab.dart',
    "title: '감사 요약'",
  ),
  _ExpectedSection(
    'Current Flutter `HistoryAuditTab` section `PNL 감사`',
    'lib/presentation/history/history_audit_tab.dart',
    "title: 'PNL 감사'",
  ),
  _ExpectedSection(
    'Current Flutter `HistoryAuditTab` section `내 체결 감사`',
    'lib/presentation/history/history_audit_tab.dart',
    "title: '내 체결 감사'",
  ),
  _ExpectedSection(
    'Current Flutter `HistoryAuditTab` section `운용 원장 감사`',
    'lib/presentation/history/history_audit_tab.dart',
    "title: '운용 원장 감사'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` section `동파법 설정`',
    'lib/presentation/operations/ops_config_section.dart',
    "title: '동파법 설정'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` 작은루프/큰루프 작업 영역',
    'lib/presentation/operations/operations_tab.dart',
    "items: const ['작은루프 · 운용', '큰루프 · 배분']",
  ),
  _ExpectedSection(
    'Current Flutter breakout operation `돌파매매 설정`',
    'lib/presentation/operations/breakout_operation_view.dart',
    "title: '돌파매매 설정'",
  ),
  _ExpectedSection(
    'Current Flutter breakout operation `돌파 데이터`',
    'lib/presentation/operations/breakout_operation_view.dart',
    "title: '돌파 데이터'",
  ),
  _ExpectedSection(
    'Current Flutter breakout operation `돌파 예정 주문`',
    'lib/presentation/operations/breakout_operation_view.dart',
    "title: '돌파 예정 주문'",
  ),
  _ExpectedSection(
    'Current Flutter `TodayTab` section `돌파매매 주문 후보`',
    'lib/presentation/today/today_tab.dart',
    "title: '돌파매매 주문 후보'",
  ),
  _ExpectedSection(
    'Current Flutter `StrategyDetailScreen` 모니터링 세그먼트의 HistoryAuditTab',
    'lib/presentation/operations/strategy_detail_screen.dart',
    'Expanded(flex: 3, child: HistoryAuditTab())',
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` section `데이터`',
    'lib/presentation/operations/ops_config_section.dart',
    "title: '데이터'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` section `Order Prep`',
    'lib/presentation/operations/ops_order_section.dart',
    "title: 'Order Prep'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `브로커 준비 행`',
    'lib/presentation/operations/ops_order_section.dart',
    "title: '브로커 준비 행'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `합산 주문 내역`',
    'lib/presentation/operations/ops_order_section.dart',
    "title: '합산 주문 내역'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` section `고급 운용`',
    'lib/presentation/operations/ops_advanced_section.dart',
    "title: '고급 운용'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `전략 준비도`',
    'lib/presentation/operations/ops_advanced_section.dart',
    "title: '전략 준비도'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `전략 배분과 실행 모드`',
    'lib/presentation/operations/ops_strategy_settings_section.dart',
    "title: '전략 배분과 실행 모드'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `진단 · 수식 정책`',
    'lib/presentation/operations/ops_diagnostics_section.dart',
    "title: '진단 · 수식 정책'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `리플레이 · 시뮬레이션`',
    'lib/presentation/operations/ops_diagnostics_section.dart',
    "title: '리플레이 · 시뮬레이션'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `구성 스윕`',
    'lib/presentation/operations/sweep_card.dart',
    "title: '구성 스윕'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `페이퍼 · KIS 드라이런`',
    'lib/presentation/operations/ops_advanced_section.dart',
    "title: '페이퍼 · KIS 드라이런'",
  ),
  _ExpectedSection(
    'Current Flutter `OperationsTab` panel `계좌 대사`',
    'lib/presentation/operations/ops_advanced_section.dart',
    "title: '계좌 대사'",
  ),
  _ExpectedSection(
    'Current Flutter operations paper session card',
    'lib/presentation/operations/paper_session_card.dart',
    "title: '페이퍼 세션'",
  ),
  _ExpectedSection(
    'Current Flutter operations backtest stats card',
    'lib/presentation/operations/backtest_stats_card.dart',
    "title: '성과 통계'",
  ),
  _ExpectedSection(
    'Current Flutter backtest lab card',
    'lib/presentation/verification/backtest_lab_card.dart',
    "title: '백테스트 랩'",
  ),
  _ExpectedSection(
    'Current Flutter verification page title',
    'lib/presentation/verification/verification_page.dart',
    "Text('검증·시뮬레이션')",
  ),
  _ExpectedSection(
    'Current Flutter `DongpaLiveOrderSection` verification entry card',
    'lib/presentation/operations/dongpa_live_order_section.dart',
    "title: '검증·시뮬레이션'",
  ),
  _ExpectedSection(
    'Current Flutter audit order lifecycle card',
    'lib/presentation/history/order_lifecycle_card.dart',
    "title: '주문 생명주기'",
  ),
  _ExpectedSection(
    'Current Flutter `DongpaLiveOrderSection` section `라이브 게이트`',
    'lib/presentation/operations/dongpa_live_order_section.dart',
    "title: '라이브 게이트'",
  ),
  _ExpectedSection(
    'Current Flutter `DongpaLiveOrderSection` section `주문 입력`',
    'lib/presentation/operations/dongpa_live_order_section.dart',
    "title: '주문 입력'",
  ),
  _ExpectedSection(
    'Current Flutter regime dashboard status card',
    'lib/presentation/regime/regime_dashboard_cards.dart',
    "title: '레짐 판단'",
  ),
  _ExpectedSection(
    'Current Flutter regime dashboard signal summary card',
    'lib/presentation/regime/regime_dashboard_cards.dart',
    "title: '핵심 신호 요약'",
  ),
  _ExpectedSection(
    'Current Flutter regime proposal row',
    'lib/presentation/regime/regime_proposal_card.dart',
    "title: '레짐 제안'",
  ),
  _ExpectedSection(
    'Current Flutter regime audit card',
    'lib/presentation/regime/regime_audit_card.dart',
    "title: '레짐 감사'",
  ),
  _ExpectedSection(
    'Current Flutter `AccountTab` body',
    'lib/presentation/account/account_tab.dart',
    '_AccountBody',
  ),
  _ExpectedSection(
    'Current Flutter `AccountTab` section `계좌 잔고`',
    'lib/presentation/account/account_tab.dart',
    "title: '계좌 잔고'",
  ),
  _ExpectedSection(
    'Current Flutter `AccountTab` section `동파 대사`',
    'lib/presentation/account/account_reconciliation_card.dart',
    "title: '동파 대사'",
  ),
  _ExpectedSection(
    'Current Flutter AccountTab connects the comparison to account history',
    'lib/presentation/account/account_tab.dart',
    'AccountReconciliationCard(',
  ),
  _ExpectedSection(
    'Current Flutter `AccountTab` section `보유 종목`',
    'lib/presentation/account/holdings_card.dart',
    "title: '보유 종목 (",
  ),
  _ExpectedSection(
    'Current Flutter AccountTab connects the holdings rows',
    'lib/presentation/account/account_tab.dart',
    'HoldingsCard(',
  ),
  _ExpectedSection(
    'Current Flutter `AccountTab` section `미체결 주문`',
    'lib/presentation/account/order_history_card.dart',
    "'미체결 주문 (",
  ),
  _ExpectedSection(
    'Current Flutter AccountTab connects the pending rows',
    'lib/presentation/account/account_tab.dart',
    'OrderHistoryCard.pending(',
  ),
  _ExpectedSection(
    'Current Flutter `AccountTab` section `체결 내역`',
    'lib/presentation/account/order_history_card.dart',
    "'체결 내역 (최근 30일 · 전체 ",
  ),
  _ExpectedSection(
    'Current Flutter AccountTab connects the fills rows',
    'lib/presentation/account/account_tab.dart',
    'OrderHistoryCard.fills(',
  ),
  _ExpectedSection(
    'Current Flutter `SettingsTab` section `KIS API 키`',
    'lib/presentation/settings/settings_tab.dart',
    "_InlineSectionHeader('KIS API 키')",
  ),
  _ExpectedSection(
    'Current Flutter `SettingsTab` section `계좌 정보`',
    'lib/presentation/settings/settings_tab.dart',
    "_InlineSectionHeader('계좌 정보')",
  ),
  _ExpectedSection(
    'Current Flutter `SettingsTab` section `동파 운용 바로가기`',
    'lib/presentation/settings/settings_tab.dart',
    "title: '동파 운용 바로가기'",
  ),
  _ExpectedSection(
    'Current Flutter `SettingsTab` section `알림 설정`',
    'lib/presentation/settings/settings_tab.dart',
    "title: '알림 설정'",
  ),
];

void main() {
  test('current lib/app and presentation major UI sections still exist', () {
    for (final expected in _inventory) {
      final file = File(expected.path);
      expect(file.existsSync(), isTrue, reason: '${expected.path} must exist.');
      expect(
        file.readAsStringSync(),
        contains(expected.evidenceToken),
        reason: '${expected.surface} must still be present in source.',
      );
    }
  });
}

class _ExpectedSection {
  const _ExpectedSection(this.surface, this.path, this.evidenceToken);

  final String surface;
  final String path;
  final String evidenceToken;
}
