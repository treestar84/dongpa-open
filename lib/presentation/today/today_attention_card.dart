import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/account_display_provider.dart';
import '../../providers/today_attention_provider.dart';
import '../design_system/ds_motion.dart';
import '../design_system/ds_tokens.dart';
import '../operations/strategy_detail_screen.dart';
import '../shell/nav_state.dart';
import '../theme/colors.dart';
import '../verification/verification_page.dart';
import '../widgets/section_card.dart';
import 'rehearsal_page.dart';

/// No mutations or action callbacks are exposed here. Navigation deliberately
/// keeps approval, refresh, cancellation and HALT controls at their owners.
class TodayAttentionCard extends ConsumerWidget {
  const TodayAttentionCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checks = ref.watch(todayAttentionProvider);
    if (checks.isEmpty) return const SizedBox.shrink();
    final scope = ref.watch(accountDisplayProvider);
    return _AttentionPanel(
      key: ObjectKey(scope.scope ?? scope.visibility),
      checks: checks,
    );
  }
}

class _AttentionPanel extends StatefulWidget {
  const _AttentionPanel({super.key, required this.checks});
  final List<TodayAttention> checks;

  @override
  State<_AttentionPanel> createState() => _AttentionPanelState();
}

class _AttentionPanelState extends State<_AttentionPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final checks = widget.checks;
    return SectionCard(
      key: const ValueKey('today-attention'),
      title: '먼저 확인',
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Action(check: checks.first, primary: true),
          if (checks.length > 1) ...[
            Semantics(
              expanded: _expanded,
              child: TextButton.icon(
                key: const ValueKey('today-attention-more'),
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                label: Text('다른 점검 ${checks.length - 1}개'),
              ),
            ),
            DsReveal(
              visible: _expanded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final check in checks.skip(1)) ...[
                    const Divider(),
                    _Action(check: check),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Action extends ConsumerWidget {
  const _Action({required this.check, this.primary = false});
  final TodayAttention check;
  final bool primary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reason = check.reason;
    final (title, hint) = switch (reason) {
      TodayCheck.halted => (
        '신규 주문 차단 중',
        '설정에서 차단 사유를 확인하세요. 기존 주문의 상태는 별도로 확인해야 합니다.',
      ),
      TodayCheck.haltUnknown => (
        '차단 여부 확인 필요',
        '차단 설정을 읽기 전에는 해제 여부를 판단할 수 없습니다.',
      ),
      TodayCheck.switching => ('계좌 확인 중', '증권사와 계좌가 확인되면 해당 계좌의 내역을 표시합니다.'),
      TodayCheck.identityFailed => ('계좌 구분 확인 필요', '증권사와 실전·모의 환경을 확인하세요.'),
      TodayCheck.disconnected => (
        '계좌 없이 연습하기',
        '합성 시세로 주문 계획부터 마감 후 정산까지 확인할 수 있습니다.',
      ),
      TodayCheck.journalLoading => ('주문 기록 확인 중', '이 계좌의 주문 내역을 읽고 있습니다.'),
      TodayCheck.journalFailed => (
        '주문 기록 확인 불가',
        '기록을 확인하기 전에는 같은 주문을 다시 보내지 마세요.',
      ),
      TodayCheck.awaitingReceipt => (
        '접수 미확인 · ${check.count}건',
        '다시 보내지 말고 증권사의 미체결·체결 내역과 주문번호를 대조하세요.',
      ),
      TodayCheck.automation => (
        '자동 운용 진행 중',
        '수동 주문을 검토하기 전에 자동 운용 범위를 확인하세요.',
      ),
      TodayCheck.comparisonMismatch => (
        '계좌 대사 차이 확인',
        '운용 원장의 보유·주문 기록을 계좌와 대조하세요.',
      ),
      TodayCheck.comparisonMissing => (
        '계좌 대사 근거 확인 필요',
        '최신 계좌 조회와 확인된 운용 원장이 모두 필요합니다.',
      ),
      TodayCheck.fetching => ('계좌 자료 갱신 중', '잔고와 미체결·체결 내역을 확인하고 있습니다.'),
      TodayCheck.queryFailed => ('계좌 조회 실패', '계좌에서 불러오지 못한 내역을 확인하세요.'),
      TodayCheck.incomplete => ('조회 자료 부족', '잔고와 미체결·체결 내역을 모두 확인하세요.'),
      TodayCheck.futureObservation => (
        '조회 시각 확인 필요',
        '계좌 조회 시각이 현재 시각보다 늦습니다. 기기 시각을 확인하세요.',
      ),
      TodayCheck.stale => ('계좌 조회 후 2분 경과', '최신 잔고와 미체결·체결 내역을 확인하세요.'),
      TodayCheck.price => ('가격 근거 확인 필요', '계산 기준일과 시세 누락 여부를 확인하세요.'),
    };
    final (label, action) = _target(context, ref, reason);
    final informative =
        reason == TodayCheck.disconnected ||
        reason == TodayCheck.fetching ||
        reason == TodayCheck.switching ||
        reason == TodayCheck.journalLoading ||
        reason == TodayCheck.automation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: primary,
          liveRegion: primary,
          child: Text(
            title,
            key: ValueKey('today-attention-${reason.name}'),
            style: DsTextStyles.value.copyWith(
              color: informative ? AppColors.textPrimary : AppColors.warning,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(hint, style: DsTextStyles.body),
        TextButton.icon(
          key: ValueKey('today-attention-open-${reason.name}'),
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            alignment: Alignment.centerLeft,
          ),
          onPressed: action,
          label: Text(label),
          icon: const Icon(Icons.arrow_forward, size: 18),
          iconAlignment: IconAlignment.end,
        ),
      ],
    );
  }

  (String, VoidCallback) _target(
    BuildContext context,
    WidgetRef ref,
    TodayCheck reason,
  ) => switch (reason) {
    TodayCheck.halted || TodayCheck.haltUnknown => (
      '차단 설정 확인',
      () {
        ref.read(settingsFocusProvider.notifier).state = SettingsFocus.halt;
        context.go('/settings');
      },
    ),
    TodayCheck.switching || TodayCheck.identityFailed => (
      '계좌 연결 확인',
      () {
        ref.read(settingsFocusProvider.notifier).state =
            SettingsFocus.connection;
        context.go('/settings');
      },
    ),
    TodayCheck.disconnected => ('거래일 연습 열기', () => openRehearsal(context)),
    TodayCheck.journalLoading || TodayCheck.journalFailed => (
      '실행 감사 보기',
      () => context.go('/dashboard?section=orders'),
    ),
    TodayCheck.awaitingReceipt => (
      '미확인 주문 보기',
      () => context.go('/dashboard?section=orders&filter=unconfirmed'),
    ),
    TodayCheck.automation => (
      '자동 운용 확인',
      () => openStrategyDetail(
        context,
        ref,
        'dongpa_soxl',
        focus: DongpaDetailPanel.automation,
      ),
    ),
    TodayCheck.price => (
      '전략 검증 보기',
      () => Navigator.of(context).push(VerificationPage.route()),
    ),
    TodayCheck.comparisonMissing || TodayCheck.comparisonMismatch => (
      '계좌 대사 보기',
      () {
        ref.read(accountSectionProvider.notifier).state =
            AccountSection.reconciliation;
        context.go('/account');
      },
    ),
    TodayCheck.fetching ||
    TodayCheck.queryFailed ||
    TodayCheck.incomplete ||
    TodayCheck.futureObservation ||
    TodayCheck.stale => (
      '계좌 현황 보기',
      () {
        ref.read(accountSectionProvider.notifier).state =
            AccountSection.summary;
        context.go('/account');
      },
    ),
  };
}
