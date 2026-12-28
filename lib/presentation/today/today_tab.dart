import '../../domain/orders/manual_order_approval.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/error.dart' show BusinessError, isOrderResultUnknown;
import '../../core/date_format.dart';
import '../../data/account/account_reconciliation.dart';
import '../../data/kiwoom/kiwoom_endpoints.dart' show kiwoomUsOrderSpecVerified;
import '../../providers/account_reconciliation_provider.dart';
import '../../data/kis/kis_error_mapper.dart' show formatOrderSubmitFailure;
import '../../core/us_market_hours.dart';
import '../../domain/account/account_evidence.dart';
import '../../domain/account/account_models.dart';
import '../../domain/strategy/strategy_allocation.dart';
import '../../domain/breakout/breakout_types.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/dongpa/dongpa_data_health.dart';
import '../../domain/dongpa/dongpa_execution_exception.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/strategy/kis_self_trade_guard.dart';
import '../../domain/orders/session_timeline.dart';
import '../../providers/breakout_provider.dart';
import '../../providers/broker_provider.dart';
import '../../providers/daytime_pre_approval_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/dongpa_operating_provider.dart';
import '../../providers/kis_provider.dart' show accountSnapshotProvider;
import '../../providers/order_color_mode_provider.dart';
import '../../providers/order_coordinator_provider.dart';
import '../../providers/orders_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/today_approval_provider.dart';
import '../widgets/order_review_action.dart';
import 'approval_ticket.dart';
import 'today_execution_status.dart';
import 'session_schedule_card.dart';
import '../theme/colors.dart';
import '../guide/guide_entry.dart';
import '../operations/strategy_detail_screen.dart';
import '../shell/nav_state.dart';
import '../verification/verification_page.dart';
import '../widgets/async_value_view.dart';
import '../widgets/money_text.dart';
import '../widgets/korean_text.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';

Future<void> refreshTodayData(WidgetRef ref) async {
  ref.invalidate(dongpaNowProvider);
  ref.invalidate(haltTrippedProvider);
  ref.invalidate(trackedOrdersProvider);
  ref.invalidate(dongpaPriceDataProvider);
  ref.invalidate(dongpaStateProvider);
  ref.invalidate(accountSnapshotProvider);
  await Future.wait<void>([
    ref
        .read(accountSnapshotProvider.future)
        .then<void>((_) {}, onError: (_, _) {}),
    ref.read(dongpaStateProvider.future).then<void>((_) {}, onError: (_, _) {}),
  ]);
}

class TodayTab extends ConsumerStatefulWidget {
  const TodayTab({super.key});

  @override
  ConsumerState<TodayTab> createState() => _TodayTabState();
}

class _TodayTabState extends ConsumerState<TodayTab> {
  Future<void>? _refreshing;
  Future<void> _refresh() => _refreshing ??= refreshTodayData(
    ref,
  ).whenComplete(() => _refreshing = null);

  @override
  Widget build(BuildContext context) => SessionClockHost(child: _dashboard());

  Widget _dashboard() {
    final state = ref.watch(dongpaStateProvider);
    final health = ref.watch(dongpaDataHealthProvider);
    final accountSnapshot = ref.watch(accountSnapshotProvider);
    final accountNo = ref
        .watch(activeBrokerRepositoryProvider)
        .maybeWhen(data: (repo) => repo?.accountNo, orElse: () => null);
    final brokerConfig = ref
        .watch(activeBrokerConfigStatusProvider)
        .maybeWhen(data: (status) => status, orElse: () => null);
    final orderSession = ref.watch(usEquityOrderSessionProvider);
    final isMarketClosedDate = ref.watch(usEquityMarketClosedDateProvider);
    // dongpaState 로드가 성공할 때마다 오늘 자 Performance 스냅샷을 멱등하게
    // 기록한다(모듈 F) — 값은 쓰지 않고 부수효과만 트리거한다.
    ref.watch(sessionPerformanceAutoRecordProvider);
    // 결과불명 주문 자동 해소(모듈 F 델타) — 계좌 스냅샷 로드 시 1회 트리거,
    // 값은 쓰지 않고 부수효과(감사 노트 기록)만 트리거한다.
    ref.watch(unknownOrderResolutionProvider);
    if (state.asData == null) {
      return ListView(
        children: [
          const GuideHomeHeading(),
          const SessionScheduleCard(),
          TodayExecutionStatus(onRefresh: _refresh),
          const _VerificationEntry(),
          AsyncValueView<DongpaState>(
            value: state,
            data: (_) => const SizedBox.shrink(),
            onRetry: () {
              ref.invalidate(dongpaPriceDataProvider);
              ref.invalidate(dongpaStateProvider);
              ref.invalidate(accountSnapshotProvider);
            },
          ),
        ],
      );
    }
    return AsyncValueView<DongpaState>(
      value: state,
      onRetry: () {
        ref.invalidate(dongpaPriceDataProvider);
        ref.invalidate(dongpaStateProvider);
      },
      data: (data) => _TodayBody(
        state: data,
        health: health.maybeWhen(data: (value) => value, orElse: () => null),
        onRefresh: _refresh,
        accountNo: accountNo,
        brokerConfig: brokerConfig,
        accountSnapshot: accountSnapshot.isLoading
            ? null
            : accountSnapshot.asData?.value,
        orderSession: orderSession,
        isMarketClosedDate: isMarketClosedDate,
      ),
    );
  }
}

class _VerificationEntry extends StatelessWidget {
  const _VerificationEntry();

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('today-verify-strategy'),
    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    title: const Text('주문 없이 전략 검증'),
    subtitle: const Text('백테스트 랩에서 단순 보유와 수익률·낙폭 비교'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Navigator.of(context).push(VerificationPage.route()),
  );
}

class _TodayBody extends ConsumerWidget {
  const _TodayBody({
    required this.state,
    required this.health,
    required this.onRefresh,
    required this.accountNo,
    required this.brokerConfig,
    required this.accountSnapshot,
    required this.orderSession,
    required this.isMarketClosedDate,
  });

  final DongpaState state;
  final DongpaDataHealth? health;
  final Future<void> Function() onRefresh;
  final String? accountNo;
  final BrokerConfigStatus? brokerConfig;
  final AccountSnapshot? accountSnapshot;
  final UsEquityOrderSession orderSession;
  final bool isMarketClosedDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = state.mobileView;
    final detailCount =
        view.orderCards.length +
        state.orderLines.length +
        state.mergedOrderLines.length +
        view.pendingPositions.length +
        view.yesterdayFills.length;
    final reconciliation = ref.watch(dongpaAccountReconciliationViewProvider);
    final hasReconciliationMismatch =
        reconciliation != null && reconciliation.hasMismatch;
    return RefreshIndicator(
      color: AppColors.accent,
      backgroundColor: AppColors.surface,
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const GuideHomeHeading(),
          const SessionScheduleCard(),
          if (health != null) _DongpaDataHealthBanner(health: health!),
          if (hasReconciliationMismatch)
            _DongpaReconciliationMismatchBanner(reconciliation: reconciliation),
          if (state.orderLines.isNotEmpty && brokerConfig?.isConfigured != true)
            const SectionCard(
              title: '주문 후보',
              child: Text('계좌를 연결하면 주문 후보의 제출 환경과 한도를 확인할 수 있습니다.'),
            )
          else if (state.orderLines.isNotEmpty &&
              brokerConfig?.brokerId == BrokerId.kiwoom &&
              brokerConfig?.isMock == false &&
              !kiwoomUsOrderSpecVerified)
            const SectionCard(
              title: '키움 실전 주문 잠금',
              child: Text(
                '미국주식 실전 주문과 취소는 기기 검증 전까지 차단됩니다. 계좌 조회와 모의 환경을 이용하세요.',
              ),
            )
          else if (_shouldShowRealApprovalQueue(
            lines: state.orderLines,
            config: brokerConfig,
            orderSession: orderSession,
            isMarketClosedDate: isMarketClosedDate,
          ))
            _TodayApprovalQueueCard(
              key: ObjectKey(ref.watch(activeBrokerRepositoryProvider.future)),
              lines: state.orderLines,
              onRefresh: onRefresh,
              accountNo: accountNo ?? brokerConfig?.accountMask,
              broker: brokerConfig,
              snapshot: accountSnapshot,
              dongpaState: state,
              health: health,
            )
          else if (state.orderLines.isNotEmpty && brokerConfig?.isMock == false)
            _TodayApprovalClosedNotice(
              orderSession: orderSession,
              isMarketClosedDate: isMarketClosedDate,
              lines: state.orderLines,
              dongpaState: state,
              snapshot: accountSnapshot,
              priceReady: canReviewPrice(health),
            ),
          const _BigloopCoordinationCard(),
          TodayExecutionStatus(onRefresh: onRefresh),
          const _TodayBreakoutOrderCard(),
          const _SessionChecklistCard(),
          const _VerificationEntry(),
          PageStorage(
            bucket: PageStorageBucket(),
            child: ExpansionTile(
              key: const PageStorageKey('today-operation-guide'),
              tilePadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('운영 절차 확인'),
              subtitle: const Text('장 시작 전부터 마감 후까지'),
              children: [
                _TodayRunbookCard(
                  state: state,
                  snapshot: accountSnapshot,
                  health: health,
                ),
              ],
            ),
          ),
          _AssetSummaryCard(
            snapshot: accountSnapshot,
            broker: brokerConfig?.brokerId,
          ),
          SectionCard(
            title: '참고',
            padding: EdgeInsets.zero,
            child: Material(
              color: Colors.transparent,
              child: PageStorage(
                bucket: PageStorageBucket(),
                child: Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    key: const PageStorageKey('today-reference-section'),
                    tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    title: const Text(
                      '자산 상세 · 시즌 요약 · 수량 계산 근거',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    children: [
                      _SoxlPriceCard(state: state),
                      _AssetDetailCard(snapshot: accountSnapshot),
                      _SeasonSummaryCard(
                        summary: view.seasonSummary,
                        holdingQty: state.holdingQty,
                      ),
                      _TodayCalculationAuditCard(state: state),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SectionCard(
            title: '상세 출력',
            padding: EdgeInsets.zero,
            child: Material(
              color: Colors.transparent,
              child: Theme(
                data: Theme.of(
                  context,
                ).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: const PageStorageKey('today-detail-output-section'),
                  tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  title: Text(
                    '전체 보기 · 주문/경고/포지션/체결 $detailCount건',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  children: [
                    if (view.orderCards.isNotEmpty)
                      _OrderCardsSection(cards: view.orderCards),
                    _BrokerWarningCard(
                      lines: state.orderLines,
                      snapshot: accountSnapshot,
                      state: state,
                    ),
                    if (state.mergedOrderLines.isNotEmpty)
                      _MergedOrdersCard(lines: state.mergedOrderLines),
                    if (state.orderLines.isNotEmpty)
                      _BrokerReadyRowsCard(
                        lines: state.orderLines,
                        accountNo: accountNo,
                      ),
                    if (view.pendingPositions.isNotEmpty)
                      _PendingPositionsCard(
                        positions: view.pendingPositions,
                        summary: state.boardSummary,
                      ),
                    if (view.yesterdayFills.isNotEmpty)
                      _YesterdayFillsCard(fills: view.yesterdayFills),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 전략별 입력 누락, 주문 억제와 현금 조정을 보여 주는 읽기 전용 미리보기.
class _BigloopCoordinationCard extends ConsumerWidget {
  const _BigloopCoordinationCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coordination = ref.watch(bigloopCoordinationProvider);
    return coordination.maybeWhen(
      data: (result) {
        if (result == null) return const SizedBox.shrink();
        final originalCount = result.inputs.length;
        final adjustedCount = result.submitLines.length;
        if (result.suppressedLines.isEmpty &&
            result.cashAdjustments.isEmpty &&
            result.unavailableStrategies.isEmpty &&
            !result.cashJudgmentDeferred) {
          return const SizedBox.shrink();
        }
        return InkWell(
          key: const ValueKey('bigloop-coordination-card-tap'),
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            ref.read(strategyWorkspaceProvider.notifier).state =
                StrategyWorkspace.allocation;
            StatefulNavigationShell.of(context).goBranch(4);
          },
          child: Container(
            key: const ValueKey('bigloop-coordination-card'),
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.warning.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.cashJudgmentDeferred
                      ? '주문 조정 미리보기 — 예수금 확인 대기'
                      : '주문 조정 미리보기 — 원본 $originalCount건 → 조정 $adjustedCount건',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (result.unavailableStrategies.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '계산에서 제외 · ${result.unavailableStrategies.map(strategyLabel).join(', ')}\n'
                    '전략 조회에 실패했습니다. 표시한 수량과 충돌 여부는 조회된 주문만 기준으로 합니다.',
                    key: const ValueKey('coordination-incomplete'),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
                if (result.cashJudgmentDeferred) ...[
                  const SizedBox(height: 6),
                  Text(
                    result.cashDeferralMessage,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
                for (final suppressed in result.suppressedLines) ...[
                  const SizedBox(height: 6),
                  Text(
                    '매수 보류 · ${suppressed.line.symbol} ${suppressed.line.qty}주\n${suppressed.reason}',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
                for (final adjustment in result.cashAdjustments) ...[
                  const SizedBox(height: 6),
                  Text(
                    '매수 조정 · ${strategyLabel(adjustment.strategyId)} ${adjustment.sourceRef}\n'
                    '${adjustment.originalQty}주 → ${adjustment.adjustedQty}주',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
      orElse: () => const SizedBox.shrink(),
    );
  }
}

class _DongpaReconciliationMismatchBanner extends ConsumerWidget {
  const _DongpaReconciliationMismatchBanner({required this.reconciliation});

  final DongpaAccountReconciliation reconciliation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parts = <String>[];
    if (reconciliation.holdingComparisonAvailable &&
        !reconciliation.holdingQtyMatched) {
      final diff = reconciliation.holdingQtyDiff;
      final sign = diff > 0 ? '+' : '';
      parts.add('보유 $sign$diff주');
    }
    if (reconciliation.executionReviewRequired) parts.add('체결·실제 회차 확인 필요');
    if (!reconciliation.pendingOrdersMatched) {
      final diff = reconciliation.pendingOrderDiff;
      final sign = diff > 0 ? '+' : '';
      parts.add('미체결 $sign$diff건');
    }

    return InkWell(
      key: const ValueKey('today-dongpa-reconciliation-mismatch-banner'),
      onTap: () {
        ref.read(accountSectionProvider.notifier).state =
            AccountSection.reconciliation;
        StatefulNavigationShell.of(context).goBranch(5);
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.38)),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              color: AppColors.warning,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '실계좌 불일치: ${parts.join(' · ')}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Icon(Icons.chevron_right, color: AppColors.warning, size: 18),
          ],
        ),
      ),
    );
  }
}

class _DongpaDataHealthBanner extends StatelessWidget {
  const _DongpaDataHealthBanner({required this.health});

  final DongpaDataHealth health;

  @override
  Widget build(BuildContext context) {
    final messages = <String>[];
    if (health.isPriceStale) {
      final lastPriceText = health.lastPriceDate == null
          ? '없음'
          : dateDash(health.lastPriceDate!);
      messages.add(
        '가격 데이터가 ${health.staleDays}일 뒤처져 있습니다 (마지막: $lastPriceText). '
        '주문가가 부정확할 수 있습니다.',
      );
    }
    if (health.missingDates.isNotEmpty) {
      final sample = health.missingDates.take(3).map(dateDash).join(', ');
      final more = health.missingDates.length > 3
          ? ' 외 ${health.missingDates.length - 3}일'
          : '';
      messages.add('가격 데이터 결측일이 있습니다: $sample$more');
    }
    if (health.calendarExpiring) {
      messages.add(
        '휴장 캘린더가 ${dateDash(health.calendarCoverageEnd)}까지만 등록되어 있습니다. '
        '앱 업데이트가 필요합니다.',
      );
    }
    if (messages.isEmpty) return const SizedBox.shrink();

    return Container(
      key: const ValueKey('today-dongpa-data-health-banner'),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.38)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: AppColors.warning,
                size: 18,
              ),
              SizedBox(width: 8),
              Text(
                '데이터 상태 경고',
                style: TextStyle(
                  color: AppColors.warning,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final message in messages)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                message,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TodayCalculationAuditCard extends StatelessWidget {
  const _TodayCalculationAuditCard({required this.state});

  final DongpaState state;

  @override
  Widget build(BuildContext context) {
    final row = state.records.isEmpty ? null : state.records.last;
    final seed = row?.seedAmount;
    final buyOrderPrice = row?.buyOrderPrice;
    final buyQty = state.buyOrderQty;
    final calculated = seed != null && buyOrderPrice != null
        ? (seed / buyOrderPrice).floor()
        : null;

    return SectionCard(
      title: '오늘 수량 계산 근거',
      child: Column(
        children: [
          _InfoRow('기준일', row?.date ?? '-'),
          const SizedBox(height: 6),
          _InfoRow('투자금', '\$${state.currentCapital.toStringAsFixed(2)}'),
          const SizedBox(height: 6),
          _InfoRow('현금', '\$${state.cashBalance.toStringAsFixed(2)}'),
          const SizedBox(height: 6),
          _InfoRow('1회시드', seed == null ? '-' : '\$${seed.toStringAsFixed(0)}'),
          const SizedBox(height: 6),
          _InfoRow(
            '매수주문가',
            buyOrderPrice == null
                ? '-'
                : '\$${buyOrderPrice.toStringAsFixed(2)}',
          ),
          const SizedBox(height: 6),
          _InfoRow('매수 수량', buyQty == null ? '-' : '$buyQty주'),
          if (calculated != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                'floor(${seed!.toStringAsFixed(0)} / ${buyOrderPrice!.toStringAsFixed(2)}) = $calculated',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SoxlPriceCard extends ConsumerWidget {
  const _SoxlPriceCard({required this.state});

  final DongpaState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final price = state.boardSummary.latestPrice;
    final bars = state.prices;
    double? changeAbs;
    double? changePct;
    if (price != null && bars.length >= 2) {
      final prev = bars[bars.length - 2].close;
      if (prev > 0) {
        changeAbs = price - prev;
        changePct = changeAbs / prev * 100;
      }
    }
    final isSF = state.currentMode == 'SF';
    final up = (changeAbs ?? 0) >= 0;
    final changeColor = changeAbs == null
        ? AppColors.textMuted
        : (up ? AppColors.positive : AppColors.negative);

    return SectionCard(
      title: '운용 종목 · SOXL',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                price != null ? '\$${price.toStringAsFixed(2)}' : '-',
                key: const ValueKey('today-soxl-price'),
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                ),
              ),
              const SizedBox(width: 10),
              if (changeAbs != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${up ? '+' : ''}${changeAbs.toStringAsFixed(2)} '
                    '(${up ? '+' : ''}${changePct!.toStringAsFixed(2)}%)',
                    style: TextStyle(
                      color: changeColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              StatusChip(
                label: isSF ? '안전(SF)' : '공세(AG)',
                status: isSF ? ChipStatus.info : ChipStatus.warn,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: state.lastPriceDate != null
                    ? Text(
                        '${state.lastPriceDate} 종가 기준',
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      )
                    : InkWell(
                        key: const ValueKey('today-soxl-price-missing-jump'),
                        onTap: () {
                          openStrategyDetail(
                            context,
                            ref,
                            'dongpa_soxl',
                            initialSegment: 2,
                          );
                        },
                        child: const Row(
                          children: [
                            Expanded(
                              child: Text(
                                '가격 데이터 없음 · 모니터링에서 확인',
                                style: TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              color: AppColors.textMuted,
                              size: 16,
                            ),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 돌파매매 예정 주문 후보 카드. allocation이 활성이고 예정 주문이 있을 때만
/// 렌더된다. 기본값은 비활성(preview_only·enabled=false)이라 평소엔
/// SizedBox.shrink로 접혀 기존 오늘 탭 화면을 바꾸지 않는다.
class _TodayBreakoutOrderCard extends ConsumerWidget {
  const _TodayBreakoutOrderCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref
        .watch(strategyAllocationsProvider)
        .maybeWhen(
          data: (allocations) => allocations.any(
            (a) => a.strategyId == 'breakout_soxl' && a.enabled,
          ),
          orElse: () => false,
        );
    if (!enabled) return const SizedBox.shrink();

    final lines = ref
        .watch(breakoutStateProvider)
        .maybeWhen(
          data: (state) => state.orderLines,
          orElse: () => const <BreakoutOrderLine>[],
        );
    if (lines.isEmpty) return const SizedBox.shrink();

    return SectionCard(
      key: const ValueKey('today-breakout-order-card'),
      title: '돌파매매 주문 후보',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < lines.length; i++) ...[
            _TodayBreakoutOrderRow(line: lines[i]),
            if (i < lines.length - 1) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class _TodayBreakoutOrderRow extends StatelessWidget {
  const _TodayBreakoutOrderRow({required this.line});

  final BreakoutOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType.contains('매수');
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            line.orderType,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'SOXL · ${line.qty}주 · \$${line.price.toStringAsFixed(2)}',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// 오늘 세션 체크리스트(모듈 F) 카드. 휴장일이거나 아직 로드 전/실패면
/// 리스트가 비어 카드 자체가 접힌다(ADR-0001: 빈 상태 문구 금지).
class _SessionChecklistCard extends ConsumerWidget {
  const _SessionChecklistCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref
        .watch(sessionChecklistProvider)
        .maybeWhen(
          data: (value) => value,
          orElse: () => const <SessionChecklistItem>[],
        );
    if (items.isEmpty) return const SizedBox.shrink();

    final activeSlot = ref.watch(sessionCurrentSlotProvider);
    final doneCount = items.where((item) => item.done).length;

    return SectionCard(
      key: const ValueKey('today-session-checklist-card'),
      title: '오늘 체크리스트',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$doneCount / ${items.length} 완료',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < items.length; i++) ...[
            _SessionChecklistRow(
              item: items[i],
              isActiveSlot: items[i].slot == activeSlot,
              onChanged: (done) =>
                  toggleSessionChecklistItem(ref, items[i].id, done),
            ),
            if (i < items.length - 1) const SizedBox(height: 2),
          ],
        ],
      ),
    );
  }
}

class _SessionChecklistRow extends StatelessWidget {
  const _SessionChecklistRow({
    required this.item,
    required this.isActiveSlot,
    required this.onChanged,
  });

  final SessionChecklistItem item;
  final bool isActiveSlot;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('today-session-checklist-item-${item.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: isActiveSlot
            ? AppColors.accent.withValues(alpha: 0.08)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Checkbox(
            value: item.done,
            onChanged: (value) => onChanged(value ?? false),
            activeColor: AppColors.statusOk,
          ),
          Expanded(
            child: Text(
              item.title,
              style: TextStyle(
                color: item.done ? AppColors.textMuted : AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                decoration: item.done ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          if (isActiveSlot)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                '지금',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

enum _ApprovalStatus {
  pending,
  submitting,
  approved,
  cancelling,
  cancelled,
  rejected,
  failed,
  // 전송 결과불명(타임아웃 등) — 브로커가 이미 접수했을 수 있어 재승인을
  // 잠가야 한다. 확정 실패(failed)와 반드시 구분한다.
  resultUnknown,
}

// SOXL is listed in the app's market symbol registry as AMEX/AMS. A buy order
// cannot rely on current balance because the user may not hold SOXL yet.
const _soxlCanonicalOrderExchange = 'AMEX';

bool _shouldShowRealApprovalQueue({
  required List<DongpaOrderLine> lines,
  required BrokerConfigStatus? config,
  required UsEquityOrderSession orderSession,
  required bool isMarketClosedDate,
}) {
  if (lines.isEmpty) return true;
  if (config?.isMock != false) return true;
  if (isMarketClosedDate) return false;
  return orderSession.isRegular;
}

class _TodayApprovalClosedNotice extends ConsumerWidget {
  const _TodayApprovalClosedNotice({
    required this.orderSession,
    required this.isMarketClosedDate,
    required this.lines,
    required this.dongpaState,
    required this.snapshot,
    required this.priceReady,
  });

  final UsEquityOrderSession orderSession;
  final bool isMarketClosedDate;
  final List<DongpaOrderLine> lines;
  final DongpaState dongpaState;
  final AccountSnapshot? snapshot;
  final bool priceReady;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(orderClockProvider)();
    final day = reviewTradingDay(now, regular: false);
    final preview = day != null && dongpaState.records.lastOrNull?.date == day;
    final colorMode = ref.watch(orderColorModeProvider);
    return SectionCard(
      key: const ValueKey('today-approval-closed-notice'),
      title: '주문 승인 대기',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isMarketClosedDate
                ? '해외 휴장일입니다. 다음 미국 정규장에 접수할 수 있습니다.'
                : orderSession == UsEquityOrderSession.closed
                ? '장외 시간 · LOC·MOC는 미국 정규장에 접수'
                : '${orderSession.label} · LOC·MOC는 정규장에 접수합니다.',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              height: 1.45,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (preview) ...[
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '주문 후보 ${lines.length}개',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const OrderPaletteButton(),
              ],
            ),
            for (final line in lines) ...[
              const Divider(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    '${_orderSide(line.orderType)} ${_orderMethod(line.orderType)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: colorMode.sideColor(
                        isBuy: line.orderType.startsWith('BUY'),
                      ),
                    ),
                  ),
                  Text('SOXL · ${line.qty}주 · ${formatDongpaUnit(line)}'),
                ],
              ),
              const SizedBox(height: 6),
              TicketAmounts(
                line: line,
                referenceClose: dongpaState.boardSummary.latestPrice,
                snapshot: snapshot,
              ),
            ],
          ],
          if (preview || ref.watch(daytimePreApprovalProvider) != null)
            PlanReview(
              state: dongpaState,
              regular: false,
              priceReady: priceReady,
            ),
        ],
      ),
    );
  }
}

class _ApprovalDecision {
  const _ApprovalDecision({
    required this.status,
    this.message,
    this.orderNo,
    this.origin,
    this.original,
  });
  final BrokerAccountRepository? origin;
  final PendingOrder? original;

  final _ApprovalStatus status;
  final String? message;
  final String? orderNo;
}

class _ApprovalHoldNotice extends ConsumerWidget {
  const _ApprovalHoldNotice({required this.hold, required this.onRefresh});
  final ReviewHold hold;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = switch (hold.action) {
      ReviewAction.refresh => '시세·계좌 새로고침',
      ReviewAction.orders => '주문 기록 확인',
      ReviewAction.ledger => '실제 원장 확인',
      ReviewAction.settings => '전략 설정 확인',
      ReviewAction.wait => null,
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('today-review-hold'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.focusAmber.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.pause_circle_outline,
                  color: AppColors.focusAmber,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hold.reason,
                    style: const TextStyle(
                      color: AppColors.focusAmber,
                      fontSize: 14,
                      height: 1.45,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (label != null)
              TextButton(
                onPressed: () {
                  switch (hold.action) {
                    case ReviewAction.refresh:
                      onRefresh();
                    case ReviewAction.orders:
                      context.go('/dashboard?section=orders');
                    case ReviewAction.ledger:
                    case ReviewAction.settings:
                      openStrategyDetail(
                        context,
                        ref,
                        dongpaSoxlStrategyId,
                        focus: hold.action == ReviewAction.ledger
                            ? DongpaDetailPanel.ledger
                            : DongpaDetailPanel.allocation,
                      );
                    case ReviewAction.wait:
                      break;
                  }
                },
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text(label),
              ),
          ],
        ),
      ),
    );
  }
}

class _TodayApprovalQueueCard extends ConsumerStatefulWidget {
  const _TodayApprovalQueueCard({
    super.key,
    required this.lines,
    required this.accountNo,
    required this.broker,
    required this.onRefresh,
    required this.snapshot,
    required this.dongpaState,
    required this.health,
  });

  final List<DongpaOrderLine> lines;
  final String? accountNo;
  final BrokerConfigStatus? broker;
  final Future<void> Function() onRefresh;
  final AccountSnapshot? snapshot;
  final DongpaState dongpaState;
  final DongpaDataHealth? health;

  @override
  ConsumerState<_TodayApprovalQueueCard> createState() =>
      _TodayApprovalQueueCardState();
}

class _TodayApprovalQueueCardState
    extends ConsumerState<_TodayApprovalQueueCard> {
  final Map<String, _ApprovalDecision> _decisions = {};
  final Set<String> _approveInFlight = {};

  /// 자전가드 판정(ADR-0008). guard off면 coordination을 watch하지 않아
  /// 렌더링·의존성 변화가 0이다.
  KisSelfTradeGuardDecision _guardDecision({required bool watch}) {
    final settings =
        (watch
                ? ref.watch(kisSelfTradeGuardProvider)
                : ref.read(kisSelfTradeGuardProvider))
            .valueOrNull ??
        KisSelfTradeGuardSettings.defaults;
    final coordination = settings.conflictResolutionActive
        ? (watch
                  ? ref.watch(bigloopCoordinationProvider)
                  : ref.read(bigloopCoordinationProvider))
              .valueOrNull
        : null;
    return evaluateSelfTradeGuard(
      settings: settings,
      coordination: coordination,
      lines: widget.lines,
      strategyId: 'dongpa_soxl',
      todayDate: _isoDate(_guardToday()),
    );
  }

  DateTime _guardToday() {
    final config = ref.read(dongpaConfigProvider).valueOrNull;
    final now = ref.read(dongpaNowProvider);
    if (config == null) return DateTime(now.year, now.month, now.day);
    return dongpaOperatingDate(config, now: now);
  }

  static String _isoDate(DateTime d) => d.toIso8601String().substring(0, 10);

  @override
  Widget build(BuildContext context) {
    final lines = widget.lines;
    final guardDecision = _guardDecision(watch: true);
    final colorMode = ref.watch(orderColorModeProvider);
    final mode = strategyRunModeOf(
      ref.watch(strategyRunStatesProvider).asData?.value,
      dongpaSoxlStrategyId,
    );
    final paper = mode == 'paper_enabled';
    final live = widget.broker?.isMock == false && !paper;
    final kisMock =
        !paper &&
        widget.broker?.brokerId == BrokerId.kis &&
        widget.broker?.isMock == true;
    final hold = live && lines.isNotEmpty
        ? ref.watch(todayLiveHoldProvider)
        : null;
    final coordination = ref.watch(bigloopCoordinationProvider).asData?.value;
    final gates = [
      for (final line in lines)
        evaluateCoordinationGate(
          coordination: coordination,
          strategyId: 'dongpa_soxl',
          sourceRef: line.sourceDate,
          isBuy: line.orderType.startsWith('BUY'),
          requestedQty: line.qty,
        ),
    ];
    final pending = [
      for (var i = 0; i < lines.length; i++)
        if (const {
          null,
          _ApprovalStatus.failed,
          _ApprovalStatus.pending,
        }.contains(_decisions[_approvalId(lines[i], i)]?.status))
          i,
    ];
    final pendingCount = pending.length;
    final preview = live && hold == null
        ? ref.watch(dongpaOperatingPreviewProvider).asData?.value
        : null;
    final mismatches = {
      if (live && hold == null)
        for (final i in pending)
          if (!gates[i].blocked &&
              matchingOperatingLine(
                    preview,
                    lines[i],
                    gates[i].adjustedQty ?? lines[i].qty,
                  ) ==
                  null)
            i,
    };
    final blocked = [
      for (var i = 0; i < lines.length; i++)
        if (kisMock && lines[i].isMarketOnClose)
          'KIS 모의 주문에서는 MOC를 보낼 수 없습니다.'
        else if (guardDecision.isSkippedBuy(lines[i]))
          '자전가드로 오늘 매수 제외'
        else if (gates[i].blocked)
          gates[i].blockReason ?? '제출 조건 확인 필요'
        else if ((live
                ? liveBuyCoordinationIssue(coordination, lines[i])
                : null)
            case final String reason)
          reason
        else if (live &&
            _resolveOrderExchange(widget.broker!, line: lines[i]) !=
                _soxlCanonicalOrderExchange)
          '실전 보류 · 잔고에서 SOXL 거래소(AMEX)를 확인하세요.'
        else if (mismatches.contains(i))
          '실제 주문표와 일치하지 않는 후보입니다.'
        else
          null,
    ];
    final ready = hold == null
        ? pending.where((i) => blocked[i] == null).length
        : 0;
    final cutoff = live
        ? todayCloseLabel(ref.watch(orderClockProvider)())
        : null;
    final latestClose = widget.dongpaState.boardSummary.latestPrice;
    final comparison = previewFarTargets(
      settings:
          ref.watch(kisSelfTradeGuardProvider).asData?.value ??
          KisSelfTradeGuardSettings.defaults,
      decision: guardDecision,
      referenceClose: canReviewPrice(widget.health) ? latestClose : null,
    );
    final seedSplit = ref.watch(dongpaConfigProvider).valueOrNull?.seedSplit;

    return SectionCard(
      title: '오늘 승인 항목',
      child: lines.isEmpty
          ? const Text(
              '오늘 승인해야 할 매수/매도 항목이 없습니다.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      ready == pendingCount
                          ? '승인 대기 $pendingCount개'
                          : '검토 가능 $ready개 · 보류 ${pendingCount - ready}개',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const OrderPaletteButton(),
                  ],
                ),
                if (widget.broker case final broker?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: live
                            ? AppColors.focusAmber
                            : AppColors.textSecondary,
                      ),
                      child: Wrap(
                        spacing: 10,
                        children: [
                          Text(
                            paper
                                ? '가상 지갑 · 증권사 전송 없음'
                                : '${broker.brokerId.displayName} · ${broker.isMock ? '모의투자' : '실전투자'}',
                          ),
                          if (cutoff != null)
                            KoreanText(
                              cutoff,
                              key: const ValueKey('today-live-cutoff'),
                            )
                          else if (kisMock)
                            const Text('모의 LOC는 일반 지정가로 제출됩니다.'),
                        ],
                      ),
                    ),
                  ),
                if (hold != null)
                  _ApprovalHoldNotice(hold: hold, onRefresh: widget.onRefresh)
                else if (mismatches.isNotEmpty)
                  _ApprovalHoldNotice(
                    hold: (
                      reason:
                          '후보 ${mismatches.length}건이 실제 원장과 다릅니다. 회차·수량·가격·방식을 확인하세요.',
                      action: ReviewAction.ledger,
                    ),
                    onRefresh: widget.onRefresh,
                  ),
                PlanReview(
                  state: widget.dongpaState,
                  regular: true,
                  priceReady: canReviewPrice(widget.health),
                  adjusted:
                      coordination == null ||
                      gates.any((g) => g.blocked || g.adjustedQty != null) ||
                      coordination.cashJudgmentDeferred ||
                      guardDecision.skippedBuyLines.isNotEmpty,
                ),
                if (comparison != null)
                  Padding(
                    key: const ValueKey('today-far-target-preview'),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      '목표가 비교 · 모두 종가보다 ${(comparison.threshold * 100).toStringAsFixed(0)}% 초과\n'
                      '현재 계획은 매도 ${comparison.sellShares}주 우선입니다. '
                      '매도를 유예한다고 가정하면 매수 후보는 ${comparison.buyShares}주입니다. '
                      '비교 결과는 주문에 적용되지 않습니다.',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 14,
                        height: 1.5,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                for (var i = 0; i < lines.length; i++) ...[
                  _TodayApprovalItemCard(
                    line: lines[i],
                    index: i,
                    accountNo: paper ? null : widget.accountNo,
                    exchange: widget.broker == null
                        ? '확인 필요'
                        : _resolveOrderExchange(
                                widget.broker!,
                                line: lines[i],
                              ) ??
                              'KIS 잔고 확인 필요',
                    decision: _decisions[_approvalId(lines[i], i)],
                    guardSkipped: guardDecision.isSkippedBuy(lines[i]),
                    held: hold != null || blocked[i] != null,
                    blockReason: blocked[i],
                    colorMode: colorMode,
                    latestClose: latestClose,
                    snapshot: paper ? null : widget.snapshot,
                    gate: gates[i],
                    openLotCount:
                        widget.dongpaState.mobileView.pendingPositions.length,
                    seedSplit: seedSplit,
                    onApprove: () => _approve(
                      lines[i],
                      i,
                      gates[i].adjustedQty ?? lines[i].qty,
                    ),
                    onReject: () => _reject(lines[i], i),
                    onCancel: () => _cancel(lines[i], i),
                  ),
                  if (i < lines.length - 1) const SizedBox(height: 10),
                ],
              ],
            ),
    );
  }

  void _reject(DongpaOrderLine line, int index) {
    final id = _approvalId(line, index);
    setState(() {
      _decisions[id] = const _ApprovalDecision(
        status: _ApprovalStatus.rejected,
        message: '거절됨 · 주문을 전송하지 않았습니다.',
      );
    });
  }

  Future<void> _cancel(DongpaOrderLine line, int index) async {
    final id = _approvalId(line, index);
    final current = _decisions[id];
    final original = current?.original;
    final origin = current?.origin;
    if (current?.status != _ApprovalStatus.approved ||
        original == null ||
        origin == null ||
        !_approveInFlight.add(id)) {
      return;
    }
    try {
      final confirmed = await _confirmCancel(
        context,
        line,
        original.orderNo,
        original.qty,
      );
      if (!confirmed || !mounted) return;
      HapticFeedback.mediumImpact();
      setState(
        () => _decisions[id] = _ApprovalDecision(
          status: _ApprovalStatus.cancelling,
          orderNo: original.orderNo,
        ),
      );
      final result = await ref
          .read(orderCancellationProvider)
          .cancel(
            origin: origin,
            original: original,
            isCurrent: () =>
                mounted &&
                identical(
                  origin,
                  ref
                      .read(orderSubmissionRepositoryProvider('dongpa_soxl'))
                      .asData
                      ?.value,
                ),
          );
      if (!mounted) return;
      setState(
        () => _decisions[id] = _ApprovalDecision(
          status: _ApprovalStatus.cancelled,
          orderNo: original.orderNo,
          message: '주문 취소 접수 · ${result.cancelOrderNo} · 잔여 수량은 계좌에서 확인하세요.',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final unknown = isOrderResultUnknown(e);
      setState(
        () => _decisions[id] = _ApprovalDecision(
          status: unknown
              ? _ApprovalStatus.resultUnknown
              : _ApprovalStatus.approved,
          orderNo: original.orderNo,
          origin: origin,
          original: original,
          message: unknown
              ? '취소 결과 확인 중 · 증권사 미체결·체결 내역을 확인하세요.'
              : formatOrderSubmitFailure(e),
        ),
      );
    } finally {
      _approveInFlight.remove(id);
      if (mounted) ref.invalidate(accountSnapshotProvider);
    }
  }

  Future<bool> _confirmCancel(
    BuildContext context,
    DongpaOrderLine line,
    String orderNo,
    String submittedQty,
  ) async {
    final label = _orderLabel(line.orderType);
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            backgroundColor: AppColors.surface,
            title: const Text(
              '주문 취소',
              style: TextStyle(
                color: AppColors.warning,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ApprovalInfoRow.dialog('종목', 'SOXL'),
                _ApprovalInfoRow.dialog('구분', label),
                _ApprovalInfoRow.dialog('가격', formatDongpaUnit(line)),
                _ApprovalInfoRow.dialog('원주문 수량', '$submittedQty주 · 남은 수량만 취소'),
                _ApprovalInfoRow.dialog('원주문번호', orderNo),
                const SizedBox(height: 8),
                const Text(
                  '이미 전송된 KIS 주문의 취소를 요청합니다. 이미 체결된 수량은 취소되지 않을 수 있습니다.',
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('닫기'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.warning,
                ),
                child: const Text(
                  '주문 취소 실행',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _approve(DongpaOrderLine line, int index, int submitQty) async {
    final plan = widget.dongpaState;
    final snapshot = widget.snapshot;
    final id = _approvalId(line, index);
    final status = _decisions[id]?.status;
    if (status != null && status != _ApprovalStatus.failed) return;
    // Set synchronously on entry (before any `await`) so a fast double-tap
    // can't slip through both hitting this guard before either sets state —
    // see operations_tab.dart's _submitInFlight for the same pattern.
    if (_approveInFlight.contains(id)) return;
    _approveInFlight.add(id);

    try {
      final config = await ref.read(activeBrokerConfigStatusProvider.future);
      if (!mounted) return;
      if (!config.isConfigured) {
        setState(() {
          _decisions[id] = _ApprovalDecision(
            status: _ApprovalStatus.failed,
            message: _configRequiredMessage(config.brokerId),
          );
        });
        return;
      }
      // stale 종가로 산출된 LOC 주문가는 이미 부정확하므로 fail-closed로
      // 승인 자체를 차단한다. 배너 경고만으로는 승인 경로가 뚫려 있었다.
      final health = widget.health;
      if (health != null && health.isPriceStale) {
        setState(() {
          _decisions[id] = _ApprovalDecision(
            status: _ApprovalStatus.failed,
            message:
                '승인 차단 — 가격 데이터가 ${health.staleDays}일 뒤처져 있어 '
                '주문가가 부정확할 수 있습니다. 시세를 새로고침해 최신 종가를 '
                '반영한 뒤 다시 승인하세요.',
          );
        });
        return;
      }

      final closedDecision = _closedRealOrderDecision(config);
      if (closedDecision != null) {
        setState(() {
          _decisions[id] = closedDecision;
        });
        return;
      }

      final side = _orderSubmitSide(line.orderType);
      final method = _orderMethod(line.orderType);
      final exchange = _resolveOrderExchange(config, line: line);
      if (exchange == null) {
        setState(() {
          _decisions[id] = const _ApprovalDecision(
            status: _ApprovalStatus.failed,
            message:
                '리얼 주문 차단 — KIS 현재잔고에서 SOXL 거래소 코드를 확인하지 못했습니다. NASD로 추정 전송하지 않습니다.',
          );
        });
        return;
      }
      final conflictMessage = _approvalConflictMessage(line, index);
      if (conflictMessage != null) {
        setState(() {
          _decisions[id] = _ApprovalDecision(
            status: _ApprovalStatus.failed,
            message: conflictMessage,
          );
        });
        return;
      }

      final repo = await ref.read(
        orderSubmissionRepositoryProvider('dongpa_soxl').future,
      );
      if (!mounted) return;
      if (repo == null) {
        throw BusinessError(_configRequiredMessage(config.brokerId));
      }
      final currentConfig = await ref.read(
        activeBrokerConfigStatusProvider.future,
      );
      if (!identical(config, currentConfig)) {
        throw const BusinessError('계좌 설정이 변경되었습니다. 주문 화면을 새로고침하세요.');
      }
      if (!mounted) return;
      if (repo.brokerId == BrokerId.kis &&
          repo.isMock &&
          line.isMarketOnClose &&
          !repo.isPaperWallet) {
        throw const BusinessError('KIS 모의투자는 지정가만 지원합니다. MOC는 가상 지갑에서 연습하세요.');
      }
      if (repo.brokerId != config.brokerId ||
          (!repo.isPaperWallet && repo.isMock != config.isMock)) {
        throw const BusinessError('표시된 계좌와 실제 제출 환경이 다릅니다. 다시 조회하세요.');
      }

      final scope = repo.isMock
          ? null
          : await ref.read(orderAccountScopeProvider.future);
      if (!mounted) return;

      final preview = repo.isMock
          ? null
          : ref.read(dongpaOperatingPreviewProvider).asData?.value;
      final operatingLineId = matchingOperatingLine(preview, line, submitQty);

      String? reviewChange() {
        if (!mounted) return '주문 화면 종료';
        final route = ref.read(
          orderSubmissionRepositoryProvider(dongpaSoxlStrategyId),
        );
        final account = ref.read(accountSnapshotProvider);
        final current = ref.read(dongpaStateProvider);
        if (route.isLoading ||
            !identical(route.asData?.value, repo) ||
            !identical(
              ref.read(activeBrokerConfigStatusProvider).asData?.value,
              config,
            ) ||
            current.isLoading ||
            !identical(current.asData?.value, plan) ||
            (!repo.isPaperWallet &&
                (account.isLoading ||
                    !identical(account.asData?.value, snapshot)))) {
          return '계좌 또는 주문 계획 변경';
        }
        if (!repo.isMock) {
          final selected = ref.read(orderAccountScopeProvider);
          if (scope == null ||
              scope.environment != 'live' ||
              scope.broker != repo.brokerId ||
              selected.isLoading ||
              selected.asData?.value?.key != scope.key) {
            return '실전 계좌 변경 또는 확인 실패';
          }
          final hold = ref.read(todayLiveHoldProvider);
          if (hold != null) return hold.reason;
          if (operatingLineId == null ||
              !identical(
                preview,
                ref.read(dongpaOperatingPreviewProvider).asData?.value,
              )) {
            return '실제 원장 또는 주문표 변경';
          }
          final now = ref.read(orderClockProvider)();
          if (snapshot == null ||
              accountEvidenceRemaining(snapshot.fetchedAt, now) ==
                  Duration.zero ||
              !todayCloseOrderOpen(now) ||
              exchange != _soxlCanonicalOrderExchange) {
            return '계좌 조회 또는 마감 주문 조건 만료';
          }
        }
        if (ref.read(dongpaDataHealthProvider).asData?.value.isPriceStale ==
            true) {
          return '종가를 다시 확인하세요';
        }
        final resolution = ref.read(bigloopCoordinationProvider);
        final coordination = resolution.asData?.value;
        if (!repo.isMock && side == 'buy') {
          final issue = liveBuyCoordinationIssue(
            resolution.isLoading ? null : coordination,
            line,
          );
          if (issue != null) return issue;
        }
        final gate = evaluateCoordinationGate(
          coordination: coordination,
          strategyId: dongpaSoxlStrategyId,
          sourceRef: line.sourceDate,
          isBuy: side == 'buy',
          requestedQty: line.qty,
        );
        if (gate.blocked ||
            (gate.adjustedQty ?? line.qty) != submitQty ||
            _guardDecision(watch: false).isSkippedBuy(line)) {
          return '조정 수량 또는 매수 제외 조건 변경';
        }
        return _approvalConflictMessage(line, index);
      }

      void checkReview() {
        final changed = reviewChange();
        if (changed != null) throw BusinessError('$changed · 계획을 새로 확인하세요.');
      }

      checkReview();
      final confirmed = await _confirmApproval(
        context,
        line,
        exchange,
        submitQty: submitQty,
        gateway: repo,
        reviewChange: reviewChange,
      );
      if (!confirmed || !mounted) return;
      checkReview();
      final approvedAt = ref.read(orderClockProvider)();
      final verifySession = captureManualSession(ref);
      HapticFeedback.mediumImpact();
      final closedAfterConfirm = _closedRealOrderDecision(config);
      if (closedAfterConfirm != null) {
        setState(() {
          _decisions[id] = closedAfterConfirm;
        });
        return;
      }

      setState(() {
        _decisions[id] = const _ApprovalDecision(
          status: _ApprovalStatus.submitting,
          message: '제출 조건 확인 중…',
        );
      });

      try {
        if (side == 'buy') {
          final OrderableAmount orderable;
          try {
            orderable = await repo.getOrderableAmount(
              symbol: 'SOXL',
              exchange: exchange,
              price: line.brokerPrice,
            );
          } catch (_) {
            throw const BusinessError(
              '주문 가능 금액 조회에 실패해 전송하지 않았습니다. 계좌 연결을 확인하세요.',
            );
          }
          if (!coversBuy(orderable, line.brokerPrice, submitQty)) {
            throw const BusinessError('주문 가능한 USD 금액과 수량을 다시 확인하세요.');
          }
        }
        if (!mounted) return;
        checkReview();
        final orderDate = dateCompact(ref.read(orderClockProvider)());
        final result = await submitManuallyApprovedOrder(
          repo,
          approvedAt: approvedAt,
          operatingCheckpointId: preview?.checkpoint.id,
          operatingLineId: operatingLineId,
          verifySession: verifySession,
          symbol: 'SOXL',
          exchange: exchange,
          side: side,
          qty: submitQty.toString(),
          price: line.brokerPrice,
          method: method,
        );
        if (!mounted) return;
        final adjustedNote = submitQty != line.qty
            ? ' (큰루프 예수금 조정: ${line.qty}주 → $submitQty주)'
            : '';
        setState(() {
          _decisions[id] = _ApprovalDecision(
            status: _ApprovalStatus.approved,
            orderNo: result.orderNo,
            origin: repo,
            original: PendingOrder(
              orderNo: result.orderNo,
              symbol: 'SOXL',
              exchange: exchange,
              side: side,
              qty: '$submitQty',
              remainingQty: '$submitQty',
              price: line.isMarketOnClose ? 0 : line.price,
              orderTime: result.orderTime,
              tradingDate: orderDate,
            ),
            message:
                '${repo.isPaperWallet ? '가상 지갑' : _brokerOrderLabel(config.brokerId)} ${repo.displayedMethod(method)} ${_orderSide(line.orderType)} 접수 ($exchange, ${result.orderNo})$adjustedNote · 체결 여부는 별도 확인',
          );
        });
        // 자전가드(ADR-0008): 동파 매도 제출이 실제 성공한 시점에만 오늘의
        // buySkipped 집행예외를 기록한다(결정적 id → append 멱등).
        if (side == 'sell') {
          try {
            await _recordSelfTradeGuardBuySkip();
          } catch (_) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('매도 접수 후 매수 미집행 기록 저장 실패 · 주문 내역을 확인하세요.'),
                ),
              );
            }
          }
        }
        if (!mounted) return;
        ref.invalidate(accountSnapshotProvider);
        ref.invalidate(dongpaStateProvider);
        ref.invalidate(dongpaPriceDataProvider);
      } catch (e) {
        if (!mounted) return;
        final isResultUnknown = isOrderResultUnknown(e);
        setState(() {
          _decisions[id] = _ApprovalDecision(
            status: isResultUnknown
                ? _ApprovalStatus.resultUnknown
                : _ApprovalStatus.failed,
            message: isResultUnknown
                ? '결과 불명 · 재제출하지 말고 증권사 앱에서 접수 여부를 먼저 확인하세요.'
                : '주문 실패: ${formatOrderSubmitFailure(e)}',
          );
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _decisions[id] = _ApprovalDecision(
            status: _ApprovalStatus.failed,
            message: '주문 준비 실패: ${formatOrderSubmitFailure(e)}',
          ),
        );
      }
    } finally {
      _approveInFlight.remove(id);
      if (mounted) ref.invalidate(trackedOrdersProvider);
    }
  }

  Future<void> _recordSelfTradeGuardBuySkip() async {
    final decision = _guardDecision(watch: false);
    if (!decision.shouldRecordBuySkipped) return;
    final settings =
        ref.read(kisSelfTradeGuardProvider).valueOrNull ??
        KisSelfTradeGuardSettings.defaults;
    if (!settings.autoApplyActive) {
      final confirmed = await _confirmGuardRecord(decision);
      if (!confirmed || !mounted) return;
    }
    final today = _guardToday();
    await ref
        .read(dongpaExecutionExceptionStoreProvider)
        .append(
          DongpaExecutionException(
            id: DongpaExecutionException.buySkippedId('dongpa_soxl', today),
            type: DongpaExecutionExceptionType.buySkipped,
            date: DongpaExecutionException.dayKey(today),
            reason: 'self_trade_guard',
          ),
        );
    if (!mounted) return;
    ref.invalidate(dongpaExecutionExceptionsProvider);
    ref.invalidate(dongpaStateProvider);
  }

  Future<bool> _confirmGuardRecord(KisSelfTradeGuardDecision decision) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            backgroundColor: AppColors.surface,
            title: const Text(
              '자전가드 기록',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ApprovalInfoRow.dialog('날짜', decision.todayDate),
                _ApprovalInfoRow.dialog(
                  '내용',
                  '매수 ${decision.skippedBuyLines.length}건 당일 스킵 기록',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('닫기'),
              ),
              ElevatedButton(
                key: const ValueKey('self-trade-guard-record-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                ),
                child: const Text('기록', style: TextStyle(color: Colors.black)),
              ),
            ],
          ),
        ) ??
        false;
  }

  _ApprovalDecision? _closedRealOrderDecision(BrokerConfigStatus config) {
    if (config.isMock) return null;
    ref.invalidate(usEquityOrderSessionProvider);
    ref.invalidate(usEquityMarketClosedDateProvider);
    if (ref.read(usEquityMarketClosedDateProvider)) {
      return const _ApprovalDecision(
        status: _ApprovalStatus.failed,
        message: '해외 휴장일입니다 — KIS 해외주식 LOC 주문을 전송할 수 없습니다. 다음 거래일에 다시 승인하세요.',
      );
    }
    final session = ref.read(usEquityOrderSessionProvider);
    if (session.isRegular) return null;
    return _ApprovalDecision(
      status: _ApprovalStatus.failed,
      message:
          '${session.label} — 실전 마감 주문 대기. '
          '미국 정규장 중 거래소별 마감 전까지 승인하세요.',
    );
  }

  Future<bool> _confirmApproval(
    BuildContext context,
    DongpaOrderLine line,
    String exchange, {
    required int submitQty,
    required BrokerAccountRepository gateway,
    required String? Function() reviewChange,
  }) async {
    final label = _orderLabel(line.orderType);
    final isBuy = line.orderType.startsWith('BUY');
    final color = ref.read(orderColorModeProvider).sideColor(isBuy: isBuy);
    final reconciliation = ref.read(dongpaAccountReconciliationViewProvider);
    // Quantity-series mismatches (holdings/pending orders) mean the local
    // book has drifted from the real account — worth a heads-up before
    // sending an order. assetDiff is excluded: it has no meaningful
    // threshold and flags on every routine price move.
    final hasQtyMismatch =
        !gateway.isMock && reconciliation != null && reconciliation.hasMismatch;
    final requested = _orderMethod(line.orderType);
    final displayed = gateway.displayedMethod(requested);
    final mockLimit = displayed != requested;
    final actualLabel = '$displayed ${_orderSide(line.orderType)}';
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            backgroundColor: AppColors.surface,
            title: KoreanText(
              '$actualLabel 최종\u00a0확인',
              style: TextStyle(
                color: color,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      gateway.orderEnvironmentLabel,
                      style: TextStyle(
                        color: gateway.isMock
                            ? AppColors.textSecondary
                            : AppColors.focusAmber,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(gateway.brokerId.shortName),
                    Text(gateway.orderAccountLabel),
                  ],
                ),
                const Divider(height: 16),
                _ApprovalInfoRow.dialog('종목', 'SOXL'),
                _ApprovalInfoRow.dialog('거래소', exchange),
                _ApprovalInfoRow.dialog(
                  mockLimit ? '전략 지시' : '방식',
                  mockLimit
                      ? label
                      : line.isMarketOnClose
                      ? '장 마감 시장가'
                      : '장 마감 지정가',
                ),
                _ApprovalInfoRow.dialog('가격', formatDongpaUnit(line)),
                _ApprovalInfoRow.dialog(
                  '수량',
                  submitQty != line.qty
                      ? '${line.qty}주 → $submitQty주 (큰루프 예수금 조정)'
                      : '${line.qty}주',
                ),
                TicketAmounts(
                  line: line,
                  snapshot: gateway.isPaperWallet ? null : widget.snapshot,
                  referenceClose: widget.dongpaState.boardSummary.latestPrice,
                  quantity: submitQty,
                ),
                const Divider(),

                ..._approvalSourceRows(line, dialog: true),
                if (!gateway.isMock) ...[
                  const SizedBox(height: 10),
                  const KoreanText(
                    '앱을 벗어나거나 계좌 조회 후 2분이 지나면 다시 확인해야 합니다.',
                    key: ValueKey('today-confirm-validity'),
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
                if (mockLimit) ...[
                  const SizedBox(height: 8),
                  const Text(
                    '모의투자는 KIS 공식 제약상 LOC가 지정가(00)로 전송됩니다. 실전은 LOC(34)로 전송됩니다.',
                    style: TextStyle(
                      color: AppColors.warning,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
                if (hasQtyMismatch) ...[
                  const SizedBox(height: 8),
                  const Text(
                    '로컬 상태와 실계좌가 불일치합니다 — 확인 후 진행하세요',
                    style: TextStyle(
                      color: AppColors.statusError,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('취소'),
              ),
              Consumer(
                builder: (_, dialogRef, _) {
                  dialogRef.watch(accountSnapshotProvider);
                  dialogRef.watch(dongpaStateProvider);
                  dialogRef.watch(bigloopCoordinationProvider);
                  dialogRef.watch(kisSelfTradeGuardProvider);
                  if (!gateway.isMock) {
                    dialogRef.watch(orderAccountScopeProvider);
                    dialogRef.watch(todayLiveHoldProvider);
                    dialogRef.watch(dongpaOperatingPreviewProvider);
                  }
                  return OrderReviewAction(
                    label: '${gateway.orderEnvironmentLabel} $actualLabel 제출',
                    gateway: gateway,
                    color: color,
                    blockReason: reviewChange(),
                  );
                },
              ),
            ],
          ),
        ) ??
        false;
  }

  String? _resolveOrderExchange(
    BrokerConfigStatus config, {
    required DongpaOrderLine line,
  }) {
    final known = _resolveKnownSoxlExchange();
    if (known != null) return known;
    if (config.isMock) return 'NASD';
    if (line.orderType.startsWith('BUY')) return _soxlCanonicalOrderExchange;
    return null;
  }

  String? _resolveKnownSoxlExchange() {
    final snapshot = widget.snapshot;
    if (snapshot == null) return null;
    for (final position in snapshot.balance.positions) {
      if (position.symbol.trim().toUpperCase() == 'SOXL') {
        final exchange = _normalizeKisOrderExchange(position.exchange);
        if (exchange != null) return exchange;
      }
    }
    for (final order in snapshot.pendingOrders) {
      if (order.symbol.trim().toUpperCase() == 'SOXL') {
        final exchange = _normalizeKisOrderExchange(order.exchange);
        if (exchange != null) return exchange;
      }
    }
    return null;
  }

  String? _approvalConflictMessage(DongpaOrderLine candidate, int index) {
    for (var i = 0; i < widget.lines.length; i++) {
      if (i == index) continue;
      final other = widget.lines[i];
      final otherDecision = _decisions[_approvalId(other, i)];
      final isActive =
          otherDecision?.status == _ApprovalStatus.approved ||
          otherDecision?.status == _ApprovalStatus.submitting ||
          otherDecision?.status == _ApprovalStatus.resultUnknown;
      if (!isActive) continue;
      final message = _lineConflictMessage(candidate: candidate, other: other);
      if (message != null) return message;
    }

    final snapshot = widget.snapshot;
    if (snapshot == null) return null;
    for (final pending in snapshot.pendingOrders) {
      if (pending.symbol.trim().toUpperCase() != 'SOXL') continue;
      final message = _pendingConflictMessage(
        candidate: candidate,
        pending: pending,
      );
      if (message != null) return message;
    }
    return null;
  }
}

class _TodayApprovalItemCard extends StatelessWidget {
  const _TodayApprovalItemCard({
    required this.line,
    required this.index,
    required this.accountNo,
    required this.exchange,
    required this.decision,
    required this.held,
    required this.blockReason,
    this.guardSkipped = false,
    this.colorMode = OrderColorMode.korean,
    required this.latestClose,
    required this.snapshot,
    required this.gate,
    this.openLotCount = 0,
    this.seedSplit,
    required this.onApprove,
    required this.onReject,
    required this.onCancel,
  });

  final DongpaOrderLine line;
  final int index;
  final String? accountNo;
  final String exchange;
  final _ApprovalDecision? decision;

  /// 자전가드 판정으로 당일 제외된 라인 — 배지 표시 + 승인 비활성.
  final bool guardSkipped;
  final bool held;
  final String? blockReason;
  final OrderColorMode colorMode;
  final double? latestClose;
  final AccountSnapshot? snapshot;
  final CoordinationGate gate;
  final int openLotCount;
  final int? seedSplit;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType.startsWith('BUY');
    final color = colorMode.sideColor(isBuy: isBuy);
    final method = _orderMethod(line.orderType);
    final side = _orderSide(line.orderType);
    final id = _approvalId(line, index);
    final status = decision?.status ?? _ApprovalStatus.pending;
    final isSubmitting = status == _ApprovalStatus.submitting;
    final isApproved = status == _ApprovalStatus.approved;
    final isCancelling = status == _ApprovalStatus.cancelling;
    final isCancelled = status == _ApprovalStatus.cancelled;
    final locked =
        isSubmitting ||
        isApproved ||
        isCancelling ||
        isCancelled ||
        status == _ApprovalStatus.rejected ||
        status == _ApprovalStatus.resultUnknown;
    final submitted = int.tryParse(decision?.original?.qty ?? '');
    final quantity = submitted ?? gate.adjustedQty ?? line.qty;
    return Container(
      key: ValueKey('today-approval-card-$id'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '$side $method',
                  style: TextStyle(
                    color: color,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                'SOXL · $quantity주 · ${formatDongpaUnit(line)}',
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (guardSkipped)
                Text(
                  '자전가드: 당일 제외',
                  key: ValueKey('today-approval-guard-skipped-$id'),
                  style: const TextStyle(
                    color: AppColors.warning,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (quantity != line.qty)
            Text(
              '현금 한도 반영 · 계획 ${line.qty}주 → $quantity주',
              style: const TextStyle(color: AppColors.warning),
            ),
          if (blockReason != null && !guardSkipped && !locked)
            Text(
              blockReason!,
              style: const TextStyle(color: AppColors.warning),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: TicketAmounts(
              line: line,
              snapshot: snapshot,
              quantity: quantity,
              referenceClose: latestClose,
            ),
          ),
          const SizedBox(height: 8),
          if (seedSplit != null && seedSplit! > 0) ...[
            _ApprovalInfoRow('분할', '보유 $openLotCount / $seedSplit회차'),
            const SizedBox(height: 4),
          ],
          _ApprovalInfoRow('계좌', _accountText(accountNo)),
          const SizedBox(height: 4),
          _ApprovalInfoRow('거래소', exchange),
          const SizedBox(height: 4),
          ..._approvalSourceRows(line, dialog: false),
          if (decision?.message != null) ...[
            const SizedBox(height: 10),
            _ApprovalStatusBanner(decision: decision!),
          ],
          const SizedBox(height: 12),
          if (isApproved || isCancelling)
            // 승인(주문 전송) 후에는 주문 취소만 가능.
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: ValueKey('today-approval-cancel-$id'),
                onPressed: isCancelling ? null : onCancel,
                icon: isCancelling
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.warning,
                        ),
                      )
                    : const Icon(Icons.undo_rounded, size: 18),
                label: Text(isCancelling ? '취소 중' : '주문 취소'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.warning,
                  side: const BorderSide(color: AppColors.warning),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            )
          else if (!locked)
            LayoutBuilder(
              builder: (context, size) {
                final reject = OutlinedButton.icon(
                  key: ValueKey('today-approval-reject-$id'),
                  onPressed: locked ? null : onReject,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: const Text('거절'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                  ),
                );
                final review = ElevatedButton.icon(
                  key: ValueKey('today-approval-approve-$id'),
                  onPressed: held ? null : onApprove,
                  icon: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          held
                              ? Icons.lock_outline
                              : Icons.arrow_forward_rounded,
                          size: 18,
                        ),
                  label: Text(held ? '보류' : '주문 검토'),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    backgroundColor: color,
                    foregroundColor: Colors.black,
                  ),
                );
                if (size.maxWidth <
                    100 + MediaQuery.textScalerOf(context).scale(14) * 7) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [reject, const SizedBox(height: 8), review],
                  );
                }
                return Row(
                  children: [
                    Expanded(flex: 4, child: reject),
                    const SizedBox(width: 8),
                    Expanded(flex: 5, child: review),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Use the same lot and dates on the ticket and the last review screen.
List<Widget> _approvalSourceRows(DongpaOrderLine line, {required bool dialog}) {
  final row = dialog ? _ApprovalInfoRow.dialog : _ApprovalInfoRow.new;
  final isBuy = line.orderType.startsWith('BUY');
  return [
    row(isBuy ? '기준일' : '매수일', line.sourceDate),
    if (!dialog) const SizedBox(height: 4),
    row(
      '근거',
      isBuy
          ? '신규 매수 후보'
          : line.isMarketOnClose
          ? '보유 기한 도래'
          : '보유분 목표가 매도',
    ),
    if (line.reservationDate case final date?) ...[
      if (!dialog) const SizedBox(height: 4),
      row('예약일', date),
    ],
    if (line.stopLossDate case final date?) ...[
      if (!dialog) const SizedBox(height: 4),
      row('손절 예정일', date),
    ],
  ];
}

class _ApprovalInfoRow extends StatelessWidget {
  const _ApprovalInfoRow(this.label, this.value) : dialog = false;
  const _ApprovalInfoRow.dialog(this.label, this.value) : dialog = true;

  final String label, value;
  final bool dialog;

  @override
  Widget build(BuildContext context) {
    // Wrap long identifiers below the label instead of splitting a date
    // or squeezing account details into a fixed-width dialog column.
    final em = MediaQuery.textScalerOf(context).scale(13);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: dialog ? 2 : 0),
      child: Wrap(
        spacing: 10,
        runSpacing: 2,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: em * 3.6),
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              color: dialog ? AppColors.textPrimary : AppColors.textSecondary,
              fontWeight: dialog ? FontWeight.w600 : FontWeight.w500,
              fontSize: 13,
              height: 1.35,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _ApprovalStatusBanner extends StatelessWidget {
  const _ApprovalStatusBanner({required this.decision});

  final _ApprovalDecision decision;

  @override
  Widget build(BuildContext context) {
    final color = switch (decision.status) {
      _ApprovalStatus.approved => AppColors.statusOk,
      _ApprovalStatus.cancelling => AppColors.accentLight,
      _ApprovalStatus.cancelled => AppColors.textSecondary,
      _ApprovalStatus.rejected => AppColors.warning,
      _ApprovalStatus.failed => AppColors.statusError,
      _ApprovalStatus.resultUnknown => AppColors.warning,
      _ApprovalStatus.submitting => AppColors.accentLight,
      _ApprovalStatus.pending => AppColors.textMuted,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        decision.message ?? '',
        style: TextStyle(
          color: color,
          fontSize: 14,
          height: 1.45,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

// KIS 문구는 test/today_tab_test.dart에서 그대로 고정 검증되므로 KIS는 리팩터
// 이전 문구를 그대로 유지하고, 키움은 브로커 라벨만 병렬로 추가한다.
String _configRequiredMessage(BrokerId brokerId) => switch (brokerId) {
  BrokerId.kis => 'KIS 설정이 필요합니다. 설정 탭에서 API 키/계좌를 확인하세요.',
  BrokerId.kiwoom => '키움 설정이 필요합니다. 설정 탭에서 API 키/계좌를 확인하세요.',
};

String _brokerOrderLabel(BrokerId brokerId) => switch (brokerId) {
  BrokerId.kis => 'KIS',
  BrokerId.kiwoom => BrokerId.kiwoom.shortName,
};

String? _normalizeKisOrderExchange(String raw) {
  final value = raw.trim().toUpperCase();
  return switch (value) {
    'NASD' || 'NAS' => 'NASD',
    'NYSE' || 'NYS' => 'NYSE',
    'AMEX' || 'AMS' || 'ASE' => 'AMEX',
    _ => null,
  };
}

String? _lineConflictMessage({
  required DongpaOrderLine candidate,
  required DongpaOrderLine other,
}) {
  final candidateSide = _orderSubmitSide(candidate.orderType);
  final otherSide = _orderSubmitSide(other.orderType);
  if (candidateSide == otherSide) return null;

  if (candidate.orderType == 'SELL_MOC' || other.orderType == 'SELL_MOC') {
    return '자전거래 방지 — 이미 승인된 ${_orderLabel(other.orderType)}와 '
        '${_orderLabel(candidate.orderType)}가 같은 종목에서 충돌할 수 있습니다. '
        '기존 승인 주문을 취소하거나 이 주문을 거절하세요.';
  }

  final buy = candidateSide == 'buy' ? candidate : other;
  final sell = candidateSide == 'sell' ? candidate : other;
  if (buy.price >= sell.price) {
    return '자전거래 방지 — LOC 매수 \$${buy.price.toStringAsFixed(2)}와 '
        'LOC 매도 \$${sell.price.toStringAsFixed(2)}의 체결 가능 가격대가 겹칩니다. '
        '둘 중 하나만 승인하세요.';
  }
  return null;
}

String? _pendingConflictMessage({
  required DongpaOrderLine candidate,
  required PendingOrder pending,
}) {
  final candidateSide = _orderSubmitSide(candidate.orderType);
  final pendingSide = pending.side.trim().toLowerCase();
  if (candidateSide == pendingSide) return null;
  if (pendingSide != 'buy' && pendingSide != 'sell') return null;

  if (candidate.orderType == 'SELL_MOC') {
    return '자전거래 방지 — 이미 접수된 KIS ${_pendingSideLabel(pendingSide)} '
        '\$${pending.price.toStringAsFixed(2)} 주문과 MOC 매도가 충돌할 수 있습니다. '
        '기존 미체결 주문을 취소하거나 이 주문을 거절하세요.';
  }

  // 시장가/MOC 미체결은 price가 0으로 조회된다. 이 값을 지정가처럼 비교하면
  // 매도 후보에서 경고가 누락되므로(0 >= 후보가가 항상 거짓) 가격 비교 없이
  // 체결 가능 가격대 전체가 겹치는 것으로 보고 무조건 경고한다.
  if (pending.price <= 0) {
    return '자전거래 방지 — 이미 접수된 KIS ${_pendingSideLabel(pendingSide)} '
        '시장가/MOC 추정 주문(표시가 없음)과 '
        '${_orderLabel(candidate.orderType)}가 충돌할 수 있습니다. '
        '기존 미체결 주문을 취소하거나 이 주문을 거절하세요.';
  }

  final buyPrice = candidateSide == 'buy' ? candidate.price : pending.price;
  final sellPrice = candidateSide == 'sell' ? candidate.price : pending.price;
  if (buyPrice >= sellPrice) {
    return '자전거래 방지 — 이미 접수된 KIS ${_pendingSideLabel(pendingSide)} '
        '\$${pending.price.toStringAsFixed(2)} 주문과 '
        '${_orderLabel(candidate.orderType)} \$${candidate.price.toStringAsFixed(2)}의 '
        '체결 가능 가격대가 겹칩니다. 기존 미체결 주문을 취소하거나 이 주문을 거절하세요.';
  }
  return null;
}

String _pendingSideLabel(String side) => side == 'buy' ? '매수' : '매도';

String _approvalId(DongpaOrderLine line, int index) =>
    '$index-${line.orderType}-${line.sourceDate}-${line.price}-${line.qty}';

String _orderSubmitSide(String orderType) =>
    orderType.startsWith('BUY') ? 'buy' : 'sell';

enum _RunbookStepStatus { done, action, warn, blocked }

class _TodayRunbookCard extends ConsumerWidget {
  const _TodayRunbookCard({
    required this.state,
    required this.snapshot,
    required this.health,
  });

  final DongpaState state;
  final AccountSnapshot? snapshot;
  final DongpaDataHealth? health;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final steps = _buildSteps(ref);
    final actionCount = steps
        .where((step) => step.status == _RunbookStepStatus.action)
        .length;
    final warningCount = steps
        .where(
          (step) =>
              step.status == _RunbookStepStatus.warn ||
              step.status == _RunbookStepStatus.blocked,
        )
        .length;

    return SectionCard(
      title: '운영 단계',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            warningCount > 0
                ? '확인 필요 $warningCount개 · 실행 $actionCount개'
                : actionCount > 0
                ? '실행할 항목 $actionCount개'
                : '오늘 필수 확인 항목이 정리되었습니다',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < steps.length; i++) ...[
            _RunbookStepRow(step: steps[i]),
            if (i < steps.length - 1)
              const Divider(height: 16, color: AppColors.border),
          ],
        ],
      ),
    );
  }

  List<_RunbookStep> _buildSteps(WidgetRef ref) {
    final view = state.mobileView;
    final latestPrice = state.boardSummary.latestPrice;
    final hasPriceData = state.lastPriceDate != null && latestPrice != null;
    final isPriceStale = health?.isPriceStale ?? false;
    final reconciliation = ref.watch(dongpaAccountReconciliationViewProvider);

    return [
      if (hasPriceData && !isPriceStale)
        _RunbookStep(
          status: _RunbookStepStatus.done,
          title: '가격 데이터 확인',
          detail:
              'SOXL ${state.lastPriceDate} 종가 \$${latestPrice.toStringAsFixed(2)}',
        )
      else if (hasPriceData)
        _RunbookStep(
          status: _RunbookStepStatus.warn,
          title: '가격 데이터 뒤처짐 (${health!.staleDays}일)',
          detail:
              'SOXL ${state.lastPriceDate} 종가 \$${latestPrice.toStringAsFixed(2)} — 전략 > 데이터에서 갱신하세요',
        )
      else
        const _RunbookStep(
          status: _RunbookStepStatus.warn,
          title: '가격 데이터 확인 필요',
          detail: '전략 > 데이터에서 가격/RSI 소스를 갱신하세요',
        ),
      _RunbookStep(
        status: _RunbookStepStatus.done,
        title: '모드/운영일 확인',
        detail:
            '${state.currentMode} · 시즌${view.season} · ${view.tradingDay}거래일 · 기준일 ${view.asOfDate}',
      ),
      if (view.yesterdayFills.isEmpty)
        const _RunbookStep(status: _RunbookStepStatus.done, title: '전일 체결 없음')
      else
        _RunbookStep(
          status: _RunbookStepStatus.action,
          title: '전일 체결 ${view.yesterdayFills.length}건 확인',
          detail: '직전 미국장 체결 내역을 운용 원장 및 계좌와 대조하세요',
        ),
      if (state.orderLines.isEmpty)
        const _RunbookStep(
          status: _RunbookStepStatus.done,
          title: 'KIS 미체결 대사 대기',
        )
      else if (reconciliation == null)
        _RunbookStep(
          status: _RunbookStepStatus.warn,
          title: 'KIS 미체결 대사 미확인',
          detail: '계좌 스냅샷을 불러와 로컬 ${state.orderLines.length}개 주문 후보와 비교하세요',
        )
      else if (reconciliation.pendingOrdersMatched)
        _RunbookStep(
          status: _RunbookStepStatus.done,
          title: 'KIS 미체결 대사 일치',
          detail:
              '로컬 ${reconciliation.localOrderCount}개 · 계좌 ${reconciliation.accountPendingOrderCount}개 · 매칭 ${reconciliation.matchedOrderCount}개',
        )
      else
        _RunbookStep(
          status: _RunbookStepStatus.blocked,
          title: 'KIS 미체결 대사 불일치',
          detail:
              '로컬 ${reconciliation.localOrderCount}개 · 계좌 ${reconciliation.accountPendingOrderCount}개 · 매칭 ${reconciliation.matchedOrderCount}개',
        ),
      if (state.orderLines.isEmpty)
        const _RunbookStep(status: _RunbookStepStatus.done, title: '오늘 주문 없음')
      else
        _RunbookStep(
          status: _RunbookStepStatus.action,
          title: '브로커 준비 행 ${state.orderLines.length}개 실행',
          detail: 'Order Prep/브로커 준비 행을 복사하거나 라이브 게이트에서 제출하세요',
        ),
    ];
  }
}

class _RunbookStep {
  const _RunbookStep({required this.status, required this.title, this.detail});

  final _RunbookStepStatus status;
  final String title;
  final String? detail;
}

class _RunbookStepRow extends StatelessWidget {
  const _RunbookStepRow({required this.step});

  final _RunbookStep step;

  @override
  Widget build(BuildContext context) {
    final icon = switch (step.status) {
      _RunbookStepStatus.done => Icons.check_circle_outline,
      _RunbookStepStatus.action => Icons.play_circle_outline,
      _RunbookStepStatus.warn => Icons.info_outline,
      _RunbookStepStatus.blocked => Icons.error_outline,
    };
    final color = switch (step.status) {
      _RunbookStepStatus.done => AppColors.statusOk,
      _RunbookStepStatus.action => AppColors.accent,
      _RunbookStepStatus.warn => AppColors.warning,
      _RunbookStepStatus.blocked => AppColors.statusError,
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                step.title,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (step.detail != null) ...[
                const SizedBox(height: 2),
                Text(
                  step.detail!,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 오늘 탭 상단에 항상 보이는 자산 1줄 요약 — 총자산·평가손익만 표시한다.
/// 예수금/평가금액 분해 등 상세는 '참고' 그룹 안의 [_AssetDetailCard]로 이동.
/// 계좌 미연결 시에는 탭하면 계좌 탭으로 이동한다.
class _AssetSummaryCard extends StatelessWidget {
  const _AssetSummaryCard({required this.snapshot, required this.broker});
  final BrokerId? broker;

  /// Real KIS account snapshot (same source as the Account tab). The Today
  /// "자산 현황" must reflect the actual brokerage balance, not the dongpa
  /// simulation. Strategy/theoretical numbers live in the calc & season cards.
  final AccountSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final snap = snapshot;
    if (snap == null || !isCompleteAccountSnapshot(snap)) {
      return InkWell(
        key: const ValueKey('today-asset-summary-no-account'),
        onTap: () => StatefulNavigationShell.of(context).goBranch(5),
        child: SectionCard(
          title: '자산 현황',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '계좌 정보를 불러오지 못했습니다.',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '계좌 탭에서 연결과 마지막 정상 조회를 확인하세요.',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right,
                    color: AppColors.textMuted,
                    size: 18,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final balance = snap.balance;
    final pnl = balance.unrealizedPnlUsd;
    final purchase = balance.totalPurchase;
    final pnlPct =
        balance.unrealizedPnlPct ??
        (purchase > 0 ? pnl / purchase * 100 : null);

    return SectionCard(
      title: '자산 현황',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${broker?.shortName ?? '선택'} 계좌 총자산',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 14,
                ),
              ),
              Text(
                '${snap.environment == 'mock' ? '모의' : '실전'} · ${localMinuteStamp(snap.fetchedAt)} 조회',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          if ((balance.cashUsdVerified || balance.totalAssetsUsd != null) &&
              balance.totalAssets.isFinite)
            MoneyText(
              balance.totalAssets,
              key: const ValueKey('today-account-total-assets'),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            )
          else
            const Text(
              'USD 예수금 확인 필요',
              style: TextStyle(color: AppColors.focusAmber),
            ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              const Text(
                '계좌 평가손익',
                style: TextStyle(color: AppColors.textSecondary),
              ),
              if (pnl.isFinite)
                MoneyText(pnl, colorize: true)
              else
                const Text('미확인'),
              if (pnlPct != null && pnlPct.isFinite) MoneyText.pct(pnlPct),
            ],
          ),
        ],
      ),
    );
  }
}

/// '참고' 그룹 안에서만 보이는 자산 상세(예수금/평가금액 분해·보유수량 등).
/// 총자산·평가손익 요약은 [_AssetSummaryCard]가 항상 보이는 위치에서 담당한다.
class _AssetDetailCard extends StatelessWidget {
  const _AssetDetailCard({required this.snapshot});

  final AccountSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final snap = snapshot;
    if (snap == null || !snap.hasPart(AccountQueryPart.balance)) {
      return const SizedBox.shrink();
    }

    final balance = snap.balance;
    Position? soxl;
    for (final p in balance.positions) {
      if (p.symbol.trim().toUpperCase() == 'SOXL') {
        soxl = p;
        break;
      }
    }
    return SectionCard(
      title: '자산 상세',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (balance.cashUsdVerified && balance.cashUsd.isFinite)
            _MoneyRow('예수금', balance.cashUsd)
          else
            const _InfoRow('예수금', 'USD 미확인'),
          const SizedBox(height: 6),
          _MoneyRow('주식 평가금액', balance.totalEvalUsd),
          const SizedBox(height: 6),
          _InfoRow('보유수량', soxl == null ? '0주' : '${soxl.qty}주'),
          if (soxl?.currentPrice != null) ...[
            const SizedBox(height: 6),
            _InfoRow('SOXL 현재가', '\$${soxl!.currentPrice!.toStringAsFixed(2)}'),
          ],
          const SizedBox(height: 10),
          Text(
            '${snap.environment == 'mock' ? '모의' : '실전'} 계좌 · ${localMinuteStamp(snap.fetchedAt)} 조회',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _MoneyRow extends StatelessWidget {
  const _MoneyRow(this.label, this.amountUsd);

  final String label;
  final double amountUsd;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        MoneyText(
          amountUsd,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

class _OrderCardsSection extends StatelessWidget {
  const _OrderCardsSection({required this.cards});

  final List<DongpaMobileOrderCard> cards;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '오늘의 주문',
      child: Column(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            _OrderCard(card: cards[i]),
            if (i < cards.length - 1)
              const Divider(height: 1, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

String _orderLabel(String orderType) => switch (orderType) {
  'BUY_LOC' => 'LOC 매수',
  'SELL_MOC' => 'MOC 매도',
  'SELL_LOC' => 'LOC 매도',
  _ => orderType,
};

String _orderSide(String orderType) =>
    orderType.startsWith('BUY') ? '매수' : '매도';

String _orderMethod(String orderType) =>
    orderType.endsWith('MOC') ? 'MOC' : 'LOC';

String _accountText(String? accountNo) => maskedBrokerAccount(accountNo);

String _orderReason({
  required String orderType,
  String? reservationDate,
  String? stopLossDate,
}) {
  if (orderType == 'BUY_LOC') {
    return stopLossDate == null
        ? '오늘 신규 매수 후보'
        : '오늘 신규 매수 후보, 손절일 $stopLossDate';
  }
  if (orderType == 'SELL_MOC') return '손절일 도래, MOC 확인 필요';
  if (reservationDate != null) return '목표가 매도 예약 확인일 $reservationDate';
  return '보유 포지션 목표가 매도';
}

String _brokerReadyText(List<DongpaOrderLine> lines, {String? accountNo}) {
  final account = maskedBrokerAccount(accountNo);
  final rows = <String>[
    'account\tsymbol\tside\tmethod\tprice\tqty\treason\treservation_date\tstop_loss_date',
  ];
  for (final line in lines) {
    rows.add(
      [
        account,
        'SOXL',
        _orderSide(line.orderType),
        _orderMethod(line.orderType),
        line.brokerPrice,
        line.qty.toString(),
        _orderReason(
          orderType: line.orderType,
          reservationDate: line.reservationDate,
          stopLossDate: line.stopLossDate,
        ),
        line.reservationDate ?? '',
        line.stopLossDate ?? '',
      ].join('\t'),
    );
  }
  return rows.join('\n');
}

String _mergedOrderText(List<DongpaMergedOrderLine> lines) {
  final rows = <String>['symbol\tside\tmethod\tprice\tqty\tsource_dates'];
  for (final line in lines) {
    rows.add(
      [
        'SOXL',
        _orderSide(line.orderType),
        _orderMethod(line.orderType),
        line.brokerPrice,
        line.qty.toString(),
        line.sourceDates.join(','),
      ].join('\t'),
    );
  }
  return rows.join('\n');
}

Future<void> _copyText(
  BuildContext context, {
  required String text,
  required String message,
}) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: AppColors.surfaceVariant,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.card});

  final DongpaMobileOrderCard card;

  @override
  Widget build(BuildContext context) {
    final isBuy = card.orderType == 'BUY_LOC';
    final label = _orderLabel(card.orderType);
    final color = isBuy ? AppColors.buy : AppColors.sell;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${formatDongpaUnit(card)}  ×  ${card.qty}주',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                Text(
                  _orderReason(
                    orderType: card.orderType,
                    reservationDate: card.reservationDate,
                    stopLossDate: card.stopLossDate,
                  ),
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                  ),
                ),
                if (card.stopLossDate != null)
                  Text(
                    '손절 예정: ${card.stopLossDate}',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                    ),
                  ),
                if (card.reservationDate != null)
                  Text(
                    '예약: ${card.reservationDate}',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            card.sourceDate,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _BrokerWarningCard extends ConsumerWidget {
  const _BrokerWarningCard({
    required this.lines,
    required this.snapshot,
    required this.state,
  });

  final List<DongpaOrderLine> lines;
  final AccountSnapshot? snapshot;
  final DongpaState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mocLines = lines.where((l) => l.orderType == 'SELL_MOC').toList();
    final reservations = lines.where((l) => l.reservationDate != null).toList();
    final reconciliation = ref.watch(dongpaAccountReconciliationViewProvider);
    final warnings = <_WarningItem>[
      if (reconciliation != null)
        _WarningItem(
          icon: reconciliation.pendingOrdersMatched
              ? Icons.check_circle_outline
              : Icons.error_outline,
          color: reconciliation.pendingOrdersMatched
              ? AppColors.statusOk
              : AppColors.statusError,
          title: reconciliation.pendingOrdersMatched
              ? 'KIS 미체결 주문 대사 일치'
              : 'KIS 미체결 주문 대사 불일치',
          detail:
              '로컬 ${reconciliation.localOrderCount}개 · 계좌 ${reconciliation.accountPendingOrderCount}개 · 매칭 ${reconciliation.matchedOrderCount}개',
        )
      else
        const _WarningItem(
          icon: Icons.cloud_off_outlined,
          color: AppColors.textMuted,
          title: 'KIS 미체결 주문 대사 미확인',
          detail: '실제 회차·잔액 확인과 접수 기록이 필요합니다. 미전송 주문 후보는 미체결로 세지 않습니다',
        ),
      for (final line in mocLines)
        _WarningItem(
          icon: Icons.priority_high,
          color: AppColors.statusError,
          title: '손절/MOC 확인',
          detail: '${line.sourceDate} 매수분 ${line.qty}주를 오늘 MOC 매도 대상으로 확인하세요',
        ),
      for (final line in reservations)
        _WarningItem(
          icon: Icons.event_available_outlined,
          color: AppColors.warning,
          title: '예약 주문 확인',
          detail:
              '${line.sourceDate} 매수분 ${line.qty}주 LOC 매도 예약일 ${line.reservationDate}',
        ),
    ];

    return SectionCard(
      title: '브로커 체크리스트',
      child: Column(
        children: [
          for (var i = 0; i < warnings.length; i++) ...[
            _WarningRow(item: warnings[i]),
            if (i < warnings.length - 1)
              const Divider(height: 16, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

class _WarningItem {
  const _WarningItem({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String detail;
}

class _WarningRow extends StatelessWidget {
  const _WarningRow({required this.item});

  final _WarningItem item;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(item.icon, size: 18, color: item.color),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                style: TextStyle(
                  color: item.color,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                item.detail,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MergedOrdersCard extends StatelessWidget {
  const _MergedOrdersCard({required this.lines});

  final List<DongpaMergedOrderLine> lines;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '합산 주문 내역',
      trailing: IconButton(
        key: const ValueKey('copy-merged-orders'),
        tooltip: '병합 주문 복사',
        icon: const Icon(Icons.copy, size: 18, color: AppColors.textSecondary),
        onPressed: () => _copyText(
          context,
          text: _mergedOrderText(lines),
          message: '병합 주문 행을 복사했습니다',
        ),
      ),
      child: Column(
        children: [
          for (var i = 0; i < lines.length; i++) ...[
            _MergedOrderRow(line: lines[i]),
            if (i < lines.length - 1)
              const Divider(height: 1, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

class _MergedOrderRow extends StatelessWidget {
  const _MergedOrderRow({required this.line});

  final DongpaMergedOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType == 'BUY_LOC';
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              _orderLabel(line.orderType),
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${formatDongpaUnit(line)} × ${line.qty}주',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            line.sourceDates.join(', '),
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _BrokerReadyRowsCard extends StatelessWidget {
  const _BrokerReadyRowsCard({required this.lines, required this.accountNo});

  final List<DongpaOrderLine> lines;
  final String? accountNo;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '브로커 준비 행',
      trailing: IconButton(
        key: const ValueKey('copy-broker-ready-orders'),
        tooltip: '브로커 행 복사',
        icon: const Icon(
          Icons.copy_all,
          size: 18,
          color: AppColors.textSecondary,
        ),
        onPressed: () => _copyText(
          context,
          text: _brokerReadyText(lines, accountNo: accountNo),
          message: '브로커 준비 행을 복사했습니다',
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '계좌 ${_accountText(accountNo)}',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 8),
          const _BrokerHeaderRow(),
          const Divider(height: 14, color: AppColors.border),
          for (var i = 0; i < lines.length; i++) ...[
            _BrokerReadyRow(line: lines[i]),
            if (i < lines.length - 1)
              const Divider(height: 1, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

class _BrokerHeaderRow extends StatelessWidget {
  const _BrokerHeaderRow();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        SizedBox(width: 74, child: Text('구분', style: _brokerHeaderStyle)),
        Expanded(child: Text('가격/수량/근거', style: _brokerHeaderStyle)),
      ],
    );
  }
}

const _brokerHeaderStyle = TextStyle(
  color: AppColors.textMuted,
  fontSize: 11,
  fontWeight: FontWeight.w600,
);

class _BrokerReadyRow extends StatelessWidget {
  const _BrokerReadyRow({required this.line});

  final DongpaOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType == 'BUY_LOC';
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 74,
            child: Text(
              '${_orderSide(line.orderType)} ${_orderMethod(line.orderType)}',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SOXL  ${formatDongpaUnit(line)}  ×  ${line.qty}주',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _orderReason(
                    orderType: line.orderType,
                    reservationDate: line.reservationDate,
                    stopLossDate: line.stopLossDate,
                  ),
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PendingPositionsCard extends StatelessWidget {
  const _PendingPositionsCard({required this.positions, required this.summary});

  final List<DongpaPendingPosition> positions;
  final DongpaBoardSummary summary;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '보유 포지션 (${positions.length})',
      child: Column(
        children: [
          for (var i = 0; i < positions.length; i++) ...[
            _PendingRow(pos: positions[i]),
            if (i < positions.length - 1)
              const Divider(height: 1, color: AppColors.border),
          ],
          const Divider(height: 16, color: AppColors.border),
          _InfoRow2('총 보유', '${summary.totalHoldQty}주'),
          const SizedBox(height: 6),
          _InfoRow2(
            '평가금액',
            summary.totalEvalAmount == null
                ? '-'
                : '\$${summary.totalEvalAmount!.toStringAsFixed(2)}',
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                '평가손익',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              MoneyText(
                summary.totalEvalPnl ?? 0,
                colorize: summary.totalEvalPnl != null,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PendingRow extends StatelessWidget {
  const _PendingRow({required this.pos});
  final DongpaPendingPosition pos;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '매수일: ${pos.buyDate}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (pos.stopLossDate != null)
                  Text(
                    '손절: ${pos.stopLossDate}',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                if (pos.pnlRate != null)
                  Text(
                    '손익률: ${pos.pnlRate!.toStringAsFixed(2)}%',
                    style: TextStyle(
                      color: pos.pnlRate! >= 0
                          ? AppColors.positive
                          : AppColors.negative,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (pos.sellTargetPrice != null)
                Text(
                  '\$${pos.sellTargetPrice!.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              if (pos.qty != null)
                Text(
                  '${pos.qty}주',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _YesterdayFillsCard extends StatelessWidget {
  const _YesterdayFillsCard({required this.fills});
  final List<DongpaYesterdayFill> fills;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '전일 체결',
      child: Column(
        children: [
          for (var i = 0; i < fills.length; i++) ...[
            _FillRow(fill: fills[i]),
            if (i < fills.length - 1)
              const Divider(height: 1, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

class _FillRow extends StatelessWidget {
  const _FillRow({required this.fill});
  final DongpaYesterdayFill fill;

  @override
  Widget build(BuildContext context) {
    final isBuy = fill.orderType == 'buy';
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              isBuy ? '매수' : '매도',
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              fill.fillPrice != null
                  ? '\$${fill.fillPrice!.toStringAsFixed(2)}  ×  ${fill.qty ?? 0}주'
                  : '-',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
          Text(
            fill.tradeDate,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _SeasonSummaryCard extends StatelessWidget {
  const _SeasonSummaryCard({required this.summary, required this.holdingQty});
  final DongpaMobileSummary summary;
  final int holdingQty;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '시즌${summary.season} 요약',
      child: Column(
        children: [
          const _SeasonMatrixHeader(),
          const SizedBox(height: 6),
          _SeasonMatrixRow(
            label: '실현 손익',
            amount: summary.seasonRealizedPnl,
            buyRate: summary.seasonRealizedBuyPnlRate,
            capitalRate: summary.seasonRealizedCapitalPnlRate,
          ),
          const Divider(height: 12, color: AppColors.border),
          _SeasonMatrixRow(
            label: '평가 손익',
            amount: summary.unrealizedPnl,
            buyRate: summary.unrealizedBuyPnlRate,
            capitalRate: summary.unrealizedCapitalPnlRate,
          ),
          const Divider(height: 16, color: AppColors.border),
          _InfoRow2('매수횟수', '${summary.buyCount}회'),
          const SizedBox(height: 6),
          _InfoRow2('손절횟수', '${summary.stopLossCount}회'),
          const SizedBox(height: 6),
          _InfoRow2('보유주식', '$holdingQty주'),
        ],
      ),
    );
  }
}

class _SeasonMatrixHeader extends StatelessWidget {
  const _SeasonMatrixHeader();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Expanded(
          child: Text(
            '종류',
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ),
        SizedBox(
          width: 84,
          child: Text(
            '손익금',
            textAlign: TextAlign.right,
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ),
        SizedBox(
          width: 88,
          child: Text(
            '매수 손익률',
            textAlign: TextAlign.right,
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ),
        SizedBox(
          width: 88,
          child: Text(
            '원금 손익률',
            textAlign: TextAlign.right,
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ),
      ],
    );
  }
}

class _SeasonMatrixRow extends StatelessWidget {
  const _SeasonMatrixRow({
    required this.label,
    required this.amount,
    required this.buyRate,
    required this.capitalRate,
  });

  final String label;
  final double amount;
  final double buyRate;
  final double capitalRate;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
        SizedBox(
          width: 84,
          child: MoneyText(
            amount,
            colorize: true,
            style: const TextStyle(fontSize: 12),
          ),
        ),
        SizedBox(
          width: 88,
          child: MoneyText(
            buyRate * 100,
            currency: '%',
            colorize: true,
            style: const TextStyle(fontSize: 12),
          ),
        ),
        SizedBox(
          width: 88,
          child: MoneyText(
            capitalRate * 100,
            currency: '%',
            colorize: true,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _InfoRow2 extends StatelessWidget {
  const _InfoRow2(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}
