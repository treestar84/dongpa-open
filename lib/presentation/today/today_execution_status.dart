import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../../domain/account/account_evidence.dart';
import '../../domain/account/account_models.dart';
import '../account/account_tab.dart';
import '../theme/colors.dart';
import '../design_system/ds_tokens.dart';
import '../widgets/status_chip.dart';
import '../../core/us_market_hours.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/strategy/strategy_allocation.dart';
import '../../providers/broker_provider.dart';
import '../../providers/account_display_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/dongpa_automation_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/orders_provider.dart';
import '../../providers/dongpa_operating_provider.dart';
import '../history/broker_verification_page.dart';
import '../shell/nav_state.dart';
import '../widgets/section_card.dart';

class TodayExecutionStatus extends ConsumerWidget {
  const TodayExecutionStatus({super.key, required this.onRefresh});
  final Future<void> Function() onRefresh;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final display = ref.watch(accountDisplayProvider);
    // A refresh can finish between minute ticks. Read the instant again so
    // that an observation newer than the previous tick is not a future one.
    ref.watch(sessionNowEtProvider);
    final now = toEt(ref.watch(orderClockProvider)().toUtc());
    final session = ref.watch(dongpaAutomationProvider);
    final halt = ref.watch(haltTrippedProvider);
    final config = ref.watch(activeBrokerConfigStatusProvider);
    final account = display.connected ? config.asData?.value : null;
    final broker = account == null || !account.isConfigured
        ? (display.visibility == AccountVisibility.checking
              ? '연결 확인 중'
              : display.visibility == AccountVisibility.unavailable
              ? '계좌 조회 실패'
              : '연결된 계좌 없음')
        : '${account.brokerId.shortName} ${account.isMock ? '모의' : '실전'} · ${account.accountMask ?? '계좌 미확인'}';
    final selected = ref.watch(selectedStrategyProvider);
    final runs = ref.watch(strategyRunStatesProvider);
    final mode = runs.asData == null
        ? '설정 확인 중'
        : strategyRunModeLabel(strategyRunModeOf(runs.asData!.value, selected));
    final market = isUsEquityMarketClosedDate(now)
        ? '미국 휴장일'
        : switch (usEquityOrderSession(now)) {
            UsEquityOrderSession.closed => '미국 장외 시간',
            final session => session.label,
          };
    final state = ref.watch(dongpaStateProvider);
    final lastQuote = DateTime.tryParse(
      state.asData?.value.fetchedAt ??
          ref.watch(dongpaPriceDataProvider).asData?.value.fetchedAt ??
          '',
    );
    final snapshot = ref.watch(accountSnapshotProvider);
    final snap =
        snapshot.isLoading ||
            snapshot.hasError ||
            !display.accepts(snapshot.asData?.value?.environment)
        ? null
        : snapshot.asData?.value;
    final complete =
        snap != null &&
        isCompleteAccountSnapshot(snap) &&
        !snapshot.isLoading &&
        !snapshot.hasError;
    final observation = !complete && account?.environment == 'real'
        ? ref.watch(brokerObservationProvider)
        : null;
    final lastObservation = observation?.isLoading == false
        ? observation?.asData?.value
        : null;
    final observedAt = complete ? snap.fetchedAt : lastObservation?.observedAt;
    final inFuture = observedAt?.isAfter(now) ?? false;
    final at = inFuture ? null : observedAt;
    bool isStale(DateTime? stamp) =>
        stamp != null &&
        (accountEvidenceRemaining(stamp, now) == Duration.zero ||
            !ref.watch(accountEvidenceFreshProvider(stamp)));

    final stale = inFuture || isStale(at);
    final accountState = snapshot.isLoading
        ? '조회 중'
        : snapshot.hasError || (snap?.errors.isNotEmpty ?? false)
        ? '조회 실패 · 재확인 필요'
        : inFuture
        ? '조회 시각 확인 필요'
        : !complete
        ? '미확인'
        : stale
        ? '오래된 조회'
        : '조회 완료';
    final orders = ref.watch(trackedOrdersProvider);
    final unknown =
        account?.isConfigured == true && !orders.isLoading && !orders.hasError
        ? orders.asData?.value.where((o) => o.awaitingReceipt).length
        : null;
    final report = account?.environment == 'real' && unknown != null
        ? ref.watch(lastReconcileReportProvider)
        : null;
    final haltUnknown = halt.isLoading || halt.hasError;
    final blocked = !haltUnknown && halt.asData?.value == true;
    final status = halt.isLoading
        ? '주문 차단 여부 확인 중'
        : halt.hasError
        ? '주문 차단 상태 조회 실패'
        : blocked
        ? 'HALT · 신규 주문 차단'
        : session.running
        ? '동파 자동 주문 가동 중'
        : '동파 자동 주문 꺼짐';
    final pendingKnown =
        !(snap?.fetchedAt.isAfter(now) ?? false) &&
        !snapshot.isLoading &&
        !snapshot.hasError &&
        (snap?.hasPart(AccountQueryPart.pending) ?? false);
    final pendingStale = isStale(snap?.fetchedAt);
    final busy = snapshot.isLoading || state.isLoading;
    final lastDate = state.asData?.value.lastPriceDate;
    return SectionCard(
      key: const ValueKey('today-dongpa-operation-status-banner'),
      padding: const EdgeInsets.all(DsSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      blocked || haltUnknown
                          ? Icons.gpp_maybe_outlined
                          : session.running
                          ? Icons.play_circle_outline
                          : Icons.pause_circle_outline,
                      color: blocked || haltUnknown
                          ? AppColors.warning
                          : session.running
                          ? AppColors.statusOk
                          : AppColors.textSecondary,
                    ),
                    Text(status, style: Theme.of(context).textTheme.titleLarge),
                  ],
                ),
              ),
              IconButton(
                tooltip: busy ? '시세와 계좌 조회 중' : '시세와 계좌 새로고침',
                onPressed: busy ? null : onRefresh,
                icon: busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(
                label: broker,
                status: account?.environment == 'real'
                    ? ChipStatus.warn
                    : ChipStatus.neutral,
              ),
              Text(
                '$market · ${hourMinute(now)} ET',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '선택 전략 · ${strategyLabel(selected)} · $mode',
            style: DsTextStyles.body,
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final pending = _OrderMetric(
                key: const ValueKey('home-open-pending'),
                label: '미체결',
                value: !pendingKnown
                    ? '확인 필요'
                    : pendingStale
                    ? '조회 당시 ${snap!.pendingOrders.length}건'
                    : '${snap!.pendingOrders.length}건',
                attention: !pendingKnown || pendingStale,
                icon: Icons.receipt_long_outlined,
                onTap: () => openAccountOrderHistory(context, ref),
              );
              final needsReview = _OrderMetric(
                key: const ValueKey('home-open-unconfirmed'),
                label: '접수 결과 확인 중',
                value: unknown == null ? '미확인' : '$unknown건',
                icon: Icons.manage_search_outlined,
                attention: (unknown ?? 0) > 0,
                onTap: () =>
                    context.go('/dashboard?section=orders&filter=unconfirmed'),
              );
              if (box.maxWidth < 250 ||
                  box.maxWidth <
                      255 * MediaQuery.textScalerOf(context).scale(14) / 14) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [pending, const SizedBox(height: 6), needsReview],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: pending),
                  const SizedBox(width: 8),
                  Expanded(child: needsReview),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          if (pendingKnown && pendingStale && !complete)
            Text(
              '미체결 조회 시각 ${localMinuteStamp(snap!.fetchedAt)}',
              style: DsTextStyles.body,
            ),
          Text(
            '계좌 $accountState · 마지막 정상 조회 ${at == null ? '미확인' : localMinuteStamp(at)}',
            style: DsTextStyles.body.copyWith(
              color:
                  stale ||
                      snapshot.hasError ||
                      (snap?.errors.isNotEmpty ?? false)
                  ? AppColors.warning
                  : null,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'SOXL 종가 ${lastDate ?? '미확인'} (미국) · 시세 수신 ${lastQuote == null ? '미확인' : localMinuteStamp(lastQuote)}',
            style: DsTextStyles.body,
          ),
          Text('조회·수신은 기기 시각', style: Theme.of(context).textTheme.bodySmall),
          if (halt.hasError && !halt.isLoading)
            TextButton(
              onPressed: () => ref.invalidate(haltTrippedProvider),
              child: const Text('차단 상태 다시 조회'),
            ),
          if (session.running) ...[
            const Divider(height: 24),
            if (display.connected) Text(session.message),
            FilledButton.tonalIcon(
              onPressed: () =>
                  ref.read(dongpaAutomationProvider.notifier).stop(),
              icon: const Icon(Icons.stop),
              label: const Text('신규 자동 주문 중지'),
            ),
            const Text('중지 후에도 접수된 주문과 보유분은 유지됩니다.'),
          ],
          if (account?.environment == 'real')
            _DailyOrderReview(date: DateTime(now.year, now.month, now.day)),
          if (display.connected &&
              ref.watch(foregroundReconciliationCountProvider) > 0)
            const Text('계좌 대사 중… 증권사의 잔고·미체결·체결 기록을 확인하고 있습니다.')
          else if (report != null &&
              !isStale(report.asOf) &&
              (report.queryFailed || (complete && !stale))) ...[
            const Divider(),
            Text(
              '최근 계좌 대사 · ${localMinuteStamp(report.asOf)}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (report.queryFailed)
              const Text('조회 실패 · 계좌 연결과 주문 기록을 확인하세요.')
            else if (report.changeSummary case final change?)
              Text(
                change.previousAt == null
                    ? '첫 대사 · 현재 미체결 ${change.pending}건'
                    : '${localMinuteStamp(change.previousAt!)} 조회 대비 새로 확인하거나 누적 수량이 늘어난 주문 ${change.newOrIncreasedFills}건 · 현재 미체결 ${change.pending}건',
              ),
            TextButton(
              onPressed: () => context.go('/dashboard?section=orders'),
              child: const Text('대사 결과와 주문 보기'),
            ),
          ],
          if (blocked)
            TextButton(
              onPressed: () => context.go('/dashboard?section=orders'),
              child: const Text('차단 사유와 주문 기록 확인'),
            ),
        ],
      ),
    );
  }
}

class _DailyOrderReview extends ConsumerWidget {
  const _DailyOrderReview({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = dateCompact(date);
    final journal = ref.watch(trackedOrdersProvider);
    final events = ref.watch(dailyOrderEventsProvider(date));
    final archived = ref.watch(dongpaPendingArchivedPlanProvider);
    final plan = archived.isLoading || archived.hasError
        ? null
        : archived.asData?.value;
    final session = ref.watch(dongpaAutomationProvider);
    final policy = ref.read(dongpaAutomationProvider.notifier).policy;
    final health = ref.watch(dongpaDataHealthProvider);
    final count = journal.isLoading || journal.hasError
        ? null
        : journal.asData?.value
              .where(
                (o) => o.tradingDate == day && o.strategyId == 'dongpa_soxl',
              )
              .length;
    final log = events.isLoading ? null : events.asData?.value;
    String reason() {
      if (count == null) {
        return journal.hasError ? '주문 원장 조회 실패' : '주문 기록 확인 중…';
      }
      if (count > 0) return '주문 원장에 $count건 기록';
      if (policy != null && day.compareTo(policy.lastDate) > 0) {
        return '현재 자동 주문 승인 기간 만료';
      }
      if (plan?.plan['date'] == day && plan!.unsubmittedLineIds.isNotEmpty) {
        return '미제출 확인 ${plan.unsubmittedLineIds.length}건 · 운용 원장 확인';
      }
      if (plan?.plan['date'] == day && (plan!.plan['lines'] as List).isEmpty) {
        return '오늘 확정한 계획에 주문 후보 없음';
      }
      if (session.running) return session.message;
      if (log == null) return events.hasError ? '운용 로그 조회 실패' : '운용 로그 확인 중…';
      if (log.isEmpty) return '오늘 기록된 전경 자동 주문 세션 없음';
      if (health.hasError || health.asData?.value.isPriceStale == true) {
        return '현재 시세 확인 필요 · 오늘 전경 실행 기록 있음';
      }
      if (log.first['event'] == 'background') return '앱이 백그라운드로 이동해 세션 중지';
      if (log.first['event'] == 'stopped' &&
          log.elementAtOrNull(1)?['event'] == 'failed') {
        final cause = switch (log[1]['failure']) {
          'authentication' => '인증 실패',
          'network' => '네트워크 조회 실패',
          'orderResultUnknown' => '주문 접수 결과 미확인',
          'storage' => '기록 저장 실패',
          _ => '운용 조건 확인 필요',
        };
        return '마지막 실행 중지 · $cause';
      }
      return session.message == '자동 확인은 정지 상태입니다.'
          ? '자동 주문 정지 · 운용 로그에서 마지막 실행 확인'
          : session.message;
    }

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('미국 ${dateDash(date)} 동파 주문'),
      subtitle: Text(reason()),
      trailing: const Icon(Icons.chevron_right),
      onTap: () {
        if (count != null && count > 0) {
          context.go('/dashboard?section=orders&dongpaDay=$day');
        } else {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const BrokerVerificationPage(),
            ),
          );
        }
      },
    );
  }
}

class _OrderMetric extends StatelessWidget {
  const _OrderMetric({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
    this.attention = false,
  });
  final String label, value;
  final IconData icon;
  final VoidCallback onTap;
  final bool attention;
  @override
  Widget build(BuildContext context) {
    final color = attention ? AppColors.warning : AppColors.textPrimary;
    return Material(
      color: attention
          ? AppColors.warning.withValues(alpha: .10)
          : AppColors.surfaceVariant,
      borderRadius: BorderRadius.circular(DsRadius.sm),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 17, color: color),
                    const Spacer(),
                    const Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(label, style: DsTextStyles.body),
                Text(
                  value,
                  style: DsTextStyles.value.copyWith(
                    color: color,
                    fontSize: 19,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
