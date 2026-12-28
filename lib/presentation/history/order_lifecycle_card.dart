import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/date_format.dart';
import '../../core/broker_fields.dart';
import '../../domain/orders/order_audit_query.dart';
import '../design_system/ds_motion.dart';
import '../design_system/ds_tokens.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/orders/order_lifecycle.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/strategy/strategy_allocation.dart';
import '../../domain/broker/broker_types.dart';
import '../../data/orders/tracked_order_store.dart';
import '../../domain/orders/order_reconciliation.dart';
import '../../providers/broker_provider.dart';
import '../../providers/account_display_provider.dart';
import '../../providers/orders_provider.dart';
import '../theme/colors.dart';
import '../operations/cancel_status_dialog.dart';
import '../widgets/section_card.dart';

/// 실경로 주문 생명주기 카드. 최근 추적 주문(시각·방향·method·현재 phase
/// 배지·전이 요약)을 보여준다. 거절 주문에는 검증된 가격 근거의 유무를 표시한다. 추적 기록이 없으면
/// [SizedBox.shrink]로 접혀 기존 감사 화면이 불변이다.
class OrderLifecycleCard extends ConsumerWidget {
  const OrderLifecycleCard({
    super.key,
    this.showEmpty = false,
    this.initialUnconfirmed = false,
    this.orderId,
    this.dongpaDay,
    this.noticeOrders = const [],
  });
  final bool showEmpty, initialUnconfirmed;
  final String? orderId, dongpaDay;
  final List<String> noticeOrders;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final generation = (
      ref.watch(activeBrokerConfigStatusProvider.future),
      ref.watch(orderAccountScopeProvider.future),
      ref.watch(trackedOrdersProvider.future),
      ref.watch(legacyOrderReviewProvider.future),
    );
    return _JournalBody(
      key: ValueKey((
        generation,
        ref.watch(accountDisplayProvider).visibility,
        initialUnconfirmed,
        orderId,
        dongpaDay,
        Object.hashAll(noticeOrders),
      )),
      source: this,
      generation: generation,
    );
  }
}

// A new account or a new ledger disposes transient controls and expansions.
class _JournalBody extends ConsumerStatefulWidget {
  const _JournalBody({
    super.key,
    required this.source,
    required this.generation,
  });
  final OrderLifecycleCard source;
  final Object generation;
  @override
  ConsumerState<_JournalBody> createState() => _JournalBodyState();
}

class _JournalBodyState extends ConsumerState<_JournalBody> {
  final _bucket = PageStorageBucket();
  late AuditStatus filter = widget.source.initialUnconfirmed
      ? AuditStatus.unconfirmed
      : AuditStatus.all;
  OrderSide? side;
  bool? reservation;
  final search = TextEditingController();
  int limit = 10;
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void _change(VoidCallback update) => setState(() {
    update();
    limit = 10;
  });

  void _reset() => _change(() {
    filter = AuditStatus.all;
    side = null;
    reservation = null;
    search.clear();
  });

  bool _current() {
    if (!mounted) return false;
    final account = ref.read(orderAccountScopeProvider);
    final ledger = ref.read(trackedOrdersProvider);
    final legacy = ref.read(legacyOrderReviewProvider);
    return !account.isLoading &&
        !account.hasError &&
        account.asData?.value != null &&
        ref.read(accountDisplayProvider).scope?.key ==
            account.requireValue!.key &&
        !ledger.isLoading &&
        !ledger.hasError &&
        !legacy.isLoading &&
        !legacy.hasError &&
        widget.generation ==
            (
              ref.read(activeBrokerConfigStatusProvider.future),
              ref.read(orderAccountScopeProvider.future),
              ref.read(trackedOrdersProvider.future),
              ref.read(legacyOrderReviewProvider.future),
            );
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final account = ref.watch(orderAccountScopeProvider);
    final display = ref.watch(accountDisplayProvider);
    final ordersAsync = ref.watch(trackedOrdersProvider);
    final legacyAsync = ref.watch(legacyOrderReviewProvider);
    final identifying =
        account.isLoading || display.visibility == AccountVisibility.checking;
    final loading =
        identifying || ordersAsync.isLoading || legacyAsync.isLoading;
    final scope =
        identifying ||
            account.hasError ||
            account.asData?.value?.key != display.scope?.key
        ? null
        : display.scope;
    final loadFailed =
        !identifying &&
        (account.hasError ||
            display.visibility == AccountVisibility.unavailable ||
            display.connected && scope == null ||
            scope != null &&
                (!ordersAsync.isLoading && ordersAsync.hasError ||
                    !legacyAsync.isLoading && legacyAsync.hasError));
    final ready = !loading && !loadFailed && scope != null;
    final legacy =
        scope != null && !legacyAsync.isLoading && !legacyAsync.hasError
        ? legacyAsync.asData?.value
        : null;
    final canReview = ready && legacy != null;
    final orders = ready ? ordersAsync.requireValue : const <TrackedOrder>[];
    final cancels = ref.watch(recentCancellationsProvider);
    final cancelFailed =
        scope != null && !cancels.isLoading && cancels.hasError;
    final cancelRows = scope == null || cancels.isLoading || cancels.hasError
        ? const <Map<String, Object?>>[]
        : cancels.requireValue;
    final broker = cancelRows.isEmpty
        ? null
        : ref.watch(activeBrokerRepositoryProvider);
    final candidate = broker == null || broker.isLoading || broker.hasError
        ? null
        : broker.asData?.value;
    final cancelAccount =
        candidate != null &&
            candidate.brokerId == scope?.broker &&
            !candidate.isMock &&
            scope?.environment == 'live'
        ? candidate
        : null;
    final auditFailure = scope == null
        ? null
        : ref.watch(orderAuditFailureProvider);
    // 재시작 대사 결과 — 위험/주의 델타(matched 제외)나 대사 불가만 표면화한다.
    final reconcileReport = scope == null
        ? null
        : ref.watch(lastReconcileReportProvider);
    final reconcileFindings = reconcileReport == null
        ? const <ReconcileFinding>[]
        : reconcileReport.findings
              .where((f) => f.type != ReconcileDeltaType.matched)
              .toList(growable: false);
    final showReconcile =
        reconcileFindings.isNotEmpty || (reconcileReport?.queryFailed ?? false);
    final focused =
        source.orderId != null ||
        source.noticeOrders.isNotEmpty ||
        source.dongpaDay != null;
    if (!source.showEmpty &&
        !focused &&
        orders.isEmpty &&
        cancelRows.isEmpty &&
        !cancelFailed &&
        auditFailure == null &&
        !showReconcile &&
        legacy == null &&
        !loadFailed) {
      return const SizedBox.shrink();
    }

    final query = OrderAuditQuery(
      text: search.text,
      status: filter,
      side: side,
      reservation: reservation,
    );
    final noticeIds = source.noticeOrders.toSet();
    final visible = orders
        .where((o) {
          if (source.orderId != null) return o.id == source.orderId;
          if (noticeIds.isNotEmpty) return noticeIds.contains(o.id);
          if (source.dongpaDay != null) {
            return recordedAuditDay(o) == source.dongpaDay &&
                o.strategyId == 'dongpa_soxl';
          }
          return query.matches(o);
        })
        .toList(growable: false);
    return PageStorage(
      bucket: _bucket,
      child: SectionCard(
        title: '주문 생명주기',
        child: Column(
          key: const ValueKey('order-lifecycle-card'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (orders.isNotEmpty && source.dongpaDay == null)
              ref
                  .watch(orderCashReservationsProvider)
                  .when(
                    skipLoadingOnRefresh: false,
                    skipLoadingOnReload: false,
                    loading: () => const Text('매수 예약금 확인 중…'),
                    error: (_, _) =>
                        const Text('매수 예약금을 읽지 못했습니다. 새 주문 전 저장 상태를 확인하세요.'),
                    data: (held) => held.isEmpty
                        ? const SizedBox.shrink()
                        : ExpansionTile(
                            key: const PageStorageKey(
                              'order-cash-reservations',
                            ),
                            tilePadding: EdgeInsets.zero,
                            title: Text(
                              '매수 원금 예약 ${held.length}건 · USD ${(held.values.fold<int>(0, (a, b) => a + b) / 100).toStringAsFixed(2)}',
                            ),
                            children: const [
                              Text(
                                '미체결·결과불명 예약은 유지합니다. 전량 체결 확인 뒤 다음 매수의 자금 재조회에서 반영합니다. 브로커 주문가능금액에서도 차감되어 있을 수 있습니다.',
                              ),
                            ],
                          ),
                  ),
            if (cancelFailed)
              const Text('취소 요청 기록을 읽지 못했습니다. 증권사의 원주문과 잔여 수량을 확인하세요.'),
            if (!focused && cancelRows.isNotEmpty)
              ExpansionTile(
                key: const PageStorageKey('recent-cancel-requests'),
                title: Text('최근 취소 요청 ${cancelRows.length}건'),
                children: [
                  for (final row in cancelRows)
                    ListTile(
                      trailing: const Icon(Icons.chevron_right),
                      onTap: cancelAccount == null || !ready
                          ? null
                          : () {
                              if (!_current() ||
                                  !identical(
                                    broker,
                                    ref.read(activeBrokerRepositoryProvider),
                                  ) ||
                                  !identical(
                                    cancels,
                                    ref.read(recentCancellationsProvider),
                                  )) {
                                return;
                              }
                              showCancelStatus(
                                context,
                                cancelAccount,
                                (
                                  date: row['trade_date'] as String,
                                  exchange: row['exchange'] as String,
                                  symbol: row['symbol'] as String,
                                  orderNo: row['order_no'] as String,
                                ),
                                receipt: row['receipt'] as String?,
                              );
                            },
                      title: Text(
                        "${row['symbol']} · 원주문 ${row['order_no']} · ${row['quantity']}주",
                      ),
                      subtitle: Text(
                        "${row['trade_date']} · ${row['receipt'] == null ? '결과 확인 중' : '취소 접수 · ${row['receipt']}'} · 체결·잔여 수량은 계좌에서 확인",
                      ),
                    ),
                ],
              ),
            if (loadFailed)
              const Text(
                '주문 기록을 읽지 못했습니다. 저장 상태와 계좌 설정을 확인하세요.',
                key: ValueKey('order-journal-load-error'),
                style: TextStyle(color: AppColors.statusError),
              ),
            if (legacy != null) ...[
              Text('계좌 미확인 이전 주문 ${legacy.orders.length}건 · 검토 전 신규 주문 차단'),
              OutlinedButton(
                key: const ValueKey('review-legacy-orders'),
                onPressed: canReview
                    ? () => _reviewLegacy(context, ref, legacy)
                    : null,
                child: const Text('이전 기록의 계좌 확인'),
              ),
            ],
            if (auditFailure != null) ...[
              Container(
                key: const ValueKey('order-audit-failure-warning'),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.statusError.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.statusError.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  '주문 감사기록 저장에 실패했습니다. 브로커 체결·미체결 내역을 '
                  '직접 확인하세요. (${auditFailure.orderId})',
                  style: const TextStyle(
                    color: AppColors.statusError,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
            if (showReconcile) ...[
              _ReconcileBanner(
                report: reconcileReport!,
                findings: reconcileFindings,
              ),
            ],
            if (ready && source.dongpaDay != null)
              Text(
                '미국 ${displayTradingDate(source.dongpaDay)} · 동파 SOXL 주문 ${visible.length}건',
              ),
            if (ready && source.noticeOrders.isNotEmpty)
              Text('알림의 주문 ${visible.length} / ${source.noticeOrders.length}건'),
            if (focused)
              TextButton(
                onPressed: () =>
                    GoRouter.of(context).go('/dashboard?section=orders'),
                child: const Text('전체 주문 보기'),
              )
            else if (orders.isNotEmpty) ...[
              _AuditFilters(
                search: search,
                status: filter,
                side: side,
                reservation: reservation,
                onSearch: () => _change(() {}),
                onStatus: (next) => _change(() => filter = next),
                onSide: (next) => _change(() => side = next),
                onReservation: (next) => _change(() => reservation = next),
              ),
              const SizedBox(height: 8),
              Text(
                '원장 전체 ${orders.length}건 · 결과 ${visible.length}건',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              if (query.filtered)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: _reset,
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('검색·필터 초기화'),
                  ),
                ),
            ],
            if (loading)
              const Text('계좌 주문 기록 조회 중…')
            else if (!loadFailed && scope == null)
              const Text('계좌를 연결하면 해당 주문 원장을 확인할 수 있습니다.')
            else if (ready && visible.isEmpty)
              Text(
                focused
                    ? '현재 선택한 계좌에서 해당 주문을 찾을 수 없습니다.'
                    : filter == AuditStatus.unconfirmed &&
                          side == null &&
                          reservation == null &&
                          query.terms.isEmpty
                    ? '접수 미확인 주문이 없습니다.'
                    : query.filtered
                    ? '검색 조건과 일치하는 주문이 없습니다.'
                    : '해당하는 실전 주문 기록이 없습니다.',
              ),
            if (visible.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '${visible.length}건 중 ${visible.length.clamp(0, limit)}건 표시',
                  style: DsTextStyles.body,
                ),
              ),
            for (final order in visible.take(limit))
              _OrderRow(
                key: ValueKey(order.id),
                order: order,
                isCurrent: _current,
                showDetails:
                    source.orderId != null || source.noticeOrders.length == 1,
              ),
            if (visible.length > limit)
              OutlinedButton.icon(
                key: const ValueKey('audit-show-more'),
                onPressed: () => setState(() => limit += 10),
                icon: const Icon(Icons.expand_more),
                label: const Text('다음 주문 더 보기'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _reviewLegacy(
    BuildContext context,
    WidgetRef ref,
    LegacyOrderReview review,
  ) async {
    if (!_current()) return;
    final store = ref.read(trackedOrderStoreProvider);
    final scope = ref.read(accountDisplayProvider).scope;
    if (scope == null) return;
    final selected = <String>{};
    bool valid() =>
        _current() &&
        identical(store, ref.read(trackedOrderStoreProvider)) &&
        identical(review, ref.read(legacyOrderReviewProvider).asData?.value) &&
        ref.read(accountDisplayProvider).scope?.key == scope.key;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => Consumer(
        builder: (context, dialogRef, _) {
          final display = dialogRef.watch(accountDisplayProvider);
          final account = dialogRef.watch(activeBrokerConfigStatusProvider);
          dialogRef.watch(legacyOrderReviewProvider);
          dialogRef.watch(trackedOrdersProvider);
          if (display.scope?.key != scope.key || !valid()) {
            return AlertDialog(
              content: const Text('계좌 또는 주문 기록이 변경되었습니다. 원장을 다시 확인하세요.'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('닫기'),
                ),
              ],
            );
          }
          final config = account.requireValue;
          return StatefulBuilder(
            builder: (context, setState) => AlertDialog(
              title: const Text('현재 계좌에 속한 기록만 선택'),
              content: SizedBox(
                width: 420,
                height: 360,
                child: ListView(
                  children: [
                    Text(
                      '${config.brokerId.displayName} · ${config.environment ?? ''} · ${config.accountMask ?? ''}\n'
                      '브로커 내역과 대조해 선택하세요. 선택하지 않은 기록은 원본에 보존됩니다. '
                      '현재 계좌 기록이 없으면 선택 없이 확인할 수 있습니다. 결과불명 주문은 이관 후에도 차단됩니다.',
                    ),
                    const SizedBox(height: 8),
                    for (final order in review.orders)
                      CheckboxListTile(
                        value: selected.contains(order.id),
                        onChanged: (value) => setState(() {
                          if (value == true) {
                            selected.add(order.id);
                          } else {
                            selected.remove(order.id);
                          }
                        }),
                        title: Text(
                          '미국 거래일 ${displayTradingDate(recordedAuditDay(order))} · '
                          '${order.symbol ?? '?'} ${order.side.name} ${order.qty}주',
                        ),
                        subtitle: Text(
                          '주문번호 ${hasBrokerIdentifier(order.orderNo) ? order.orderNo : '미확인'} · ${order.strategyId ?? '전략 미확인'}',
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('취소'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, valid()),
                  child: const Text('계좌 대조 완료'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (confirmed != true || !context.mounted || !valid()) return;
    try {
      await store.confirmLegacyReview(review, selected);
      if (!context.mounted || !valid()) return;
      ref.invalidate(legacyOrderReviewProvider);
      ref.invalidate(trackedOrdersProvider);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('기록을 이관하지 못했습니다. 계좌와 원본 상태를 확인하고 다시 시도하세요.'),
          ),
        );
      }
    }
  }
}

/// 재시작 대사 결과 배너. HALT를 요구하는 델타는 경고 톤을 강하게, 표면화만
/// 필요한 델타(미기록 미체결)·대사 불가는 주의 톤으로 보여준다.
class _ReconcileBanner extends StatelessWidget {
  const _ReconcileBanner({required this.report, required this.findings});

  final ReconcileReport report;
  final List<ReconcileFinding> findings;

  @override
  Widget build(BuildContext context) {
    final requiresHalt = report.requiresHalt;
    final tone = requiresHalt ? AppColors.statusError : AppColors.warning;
    final title = report.queryFailed
        ? '재시작 대사 실패 — 신규 매수 중단. ${report.failureReason ?? '브로커 조회 불가. 체결 내역을 직접 확인하세요.'}'
        : '재시작 대사 — ${report.summaryLine}'
              '${requiresHalt ? ' · HALT 발동됨' : ''}';
    return Container(
      key: const ValueKey('order-reconcile-banner'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tone.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: tone,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          for (final finding in findings.take(5))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                finding.detail,
                style: TextStyle(
                  color: finding.requiresHalt ? tone : AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _OrderRow extends StatelessWidget {
  const _OrderRow({
    super.key,
    required this.order,
    required this.showDetails,
    required this.isCurrent,
  });
  final bool Function() isCurrent;

  final TrackedOrder order;
  final bool showDetails;

  @override
  Widget build(BuildContext context) {
    final isBuy = order.side == OrderSide.buy;
    final createdAt = deviceLocalTime(order.createdAt);
    final timeLabel =
        '${createdAt.month.toString().padLeft(2, '0')}-${createdAt.day.toString().padLeft(2, '0')} '
        '${createdAt.hour.toString().padLeft(2, '0')}:${createdAt.minute.toString().padLeft(2, '0')}';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${isBuy ? '매수' : '매도'} ${order.method}',
                style: TextStyle(
                  color: isBuy ? AppColors.buy : AppColors.sell,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                order.method == 'MOC'
                    ? '${order.qty}주 · 체결가 미정'
                    : !order.price.isFinite || order.price <= 0
                    ? '${order.qty}주 · 단가 미확인'
                    : '${order.qty}주 @ \$${order.price.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              _PhaseBadge(order: order),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${order.symbol ?? '종목 미확인'} · ${order.strategyId == null ? '전략 미확인' : strategyLabel(order.strategyId!)}\n'
            '미국 거래일 ${displayTradingDate(recordedAuditDay(order))} · $timeLabel (기기 시각)',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          if (auditReason(order) case final reason?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                reason,
                style: const TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ),
          if (order.orderNo case final receipt?
              when hasBrokerIdentifier(receipt))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () async {
                  if (!isCurrent()) return;
                  try {
                    await Clipboard.setData(ClipboardData(text: receipt));
                    if (context.mounted && isCurrent()) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('주문번호를 복사했습니다.')),
                      );
                    }
                  } catch (_) {
                    if (context.mounted && isCurrent()) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('주문번호를 복사할 수 없습니다.')),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.copy_outlined, size: 16),
                label: Text('주문번호 $receipt'),
              ),
            )
          else
            const Text('주문번호 미확인', style: DsTextStyles.body),
          if (order.isReservation)
            Text(
              '예약 ${brokerDate(order.reservationReceiptDate) == null ? "미확인" : order.reservationReceiptDate}/${hasBrokerIdentifier(order.reservationReceiptNo) ? order.reservationReceiptNo : "결과불명"}'
              ' → 실제 주문 ${recordedAuditDay(order) ?? "미확인"}/${hasBrokerIdentifier(order.orderNo) ? order.orderNo : "연결 대기"}',
              style: const TextStyle(color: AppColors.warning, fontSize: 11),
            ),
          const SizedBox(height: 4),
          _DecisionTimeline(order: order, initiallyExpanded: showDetails),
          if (order.phase == OrderPhase.rejected) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '거절 사유는 주문 이력에서 확인하세요. 이 기록에는 검증된 재가격 기준 시세가 없습니다.',
                style: const TextStyle(color: AppColors.warning, fontSize: 11),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 접이식 의사결정 타임라인. 접힘(기본)은 "N단계 · 총 소요 X초" 한 줄, 펼치면
/// 전이별 트리 커넥터(├/└) + 시각(HH:mm:ss) + 상태 아이콘 + 노트. 대사 관련
/// 노트([대사판정]/[결과불명])는 경고 톤으로 구분한다.
class _DecisionTimeline extends StatefulWidget {
  const _DecisionTimeline({
    required this.order,
    required this.initiallyExpanded,
  });
  final bool initiallyExpanded;

  final TrackedOrder order;

  @override
  State<_DecisionTimeline> createState() => _DecisionTimelineState();
}

class _DecisionTimelineState extends State<_DecisionTimeline> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final history = widget.order.history;
    final elapsedSeconds = history.isEmpty
        ? 0
        : history.last.at
              .difference(widget.order.createdAt)
              .inSeconds
              .clamp(0, 1 << 31);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          expanded: _expanded,
          child: TextButton.icon(
            key: ValueKey('decision-timeline-${widget.order.id}'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              alignment: AlignmentDirectional.centerStart,
            ),
            onPressed: () => setState(() => _expanded = !_expanded),
            icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            label: Text(
              history.isEmpty
                  ? '주문 근거 보기'
                  : '${history.length}단계 · 총 소요 $elapsedSeconds초',
            ),
          ),
        ),
        DsReveal(
          visible: _expanded,
          child: Consumer(
            builder: (context, ref, _) => Padding(
              padding: const EdgeInsets.only(top: 6, left: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ref
                      .watch(orderPlanSourceProvider(widget.order.id))
                      .when(
                        skipLoadingOnRefresh: false,
                        skipLoadingOnReload: false,
                        loading: () => const Text('주문 근거 조회 중…'),
                        error: (_, _) => const Text('저장된 주문 근거 조회 실패'),
                        data: (source) {
                          if (source == null) {
                            return const Text('연결된 원장 계획 없음');
                          }
                          final line = source.line;
                          final reason = line.side == 'buy'
                              ? '회차 분할 매수'
                              : line.method == 'MOC'
                              ? '손절 예정일 도래'
                              : '보유 회차 목표가 매도';
                          final mode = source.mode == DongpaMode.safe
                              ? '안전'
                              : '공세';
                          return Text(
                            '계획 근거 · $reason · $mode 모드 · 전일 종가 USD ${source.previousClose.toStringAsFixed(2)}\n'
                            '${line.side == 'sell' ? '원매수 거래일' : '계획 거래일'} ${displayTradingDate(line.id.split(':').last)} (미국)',
                          );
                        },
                      ),
                  for (var i = 0; i < history.length; i++)
                    _DecisionStep(
                      transition: history[i],
                      awaitingReceipt:
                          widget.order.awaitingReceipt &&
                          history[i].to == OrderPhase.submitted,
                      isLast: i == history.length - 1,
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String _phaseName(OrderPhase phase) => switch (phase) {
  OrderPhase.draft => '초안',
  OrderPhase.validated => '검증 완료',
  OrderPhase.submitted => '제출',
  OrderPhase.partiallyFilled => '부분체결',
  OrderPhase.filled => '전량체결',
  OrderPhase.rejected => '거절',
  OrderPhase.cancelled => '취소',
  OrderPhase.expired => '만료',
};

class _DecisionStep extends StatelessWidget {
  const _DecisionStep({
    required this.transition,
    required this.isLast,
    required this.awaitingReceipt,
  });

  final PhaseTransition transition;
  final bool isLast, awaitingReceipt;

  @override
  Widget build(BuildContext context) {
    final isBad =
        transition.to == OrderPhase.rejected ||
        transition.to == OrderPhase.expired;
    final note = transition.note;
    final isReconcileNote =
        note != null &&
        (note.contains(reconcileVerdictMarker) ||
            note.contains(unknownResultMarker));
    final toneColor = isBad
        ? AppColors.statusError
        : isReconcileNote || awaitingReceipt
        ? AppColors.warning
        : AppColors.statusOk;
    final at = deviceLocalTime(transition.at);
    final timeLabel =
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}:'
        '${at.second.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isLast ? '└─' : '├─',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(width: 4),
          Icon(
            isBad
                ? Icons.error
                : awaitingReceipt
                ? Icons.schedule
                : Icons.check_circle,
            size: 12,
            color: toneColor,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_phaseName(transition.from)} → ${awaitingReceipt ? '전송 시도 · 접수 확인 중' : _phaseName(transition.to)} · $timeLabel (기기 시각)',
                  style: TextStyle(
                    color: isReconcileNote
                        ? AppColors.warning
                        : AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                if (note != null)
                  Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: isReconcileNote
                        ? BoxDecoration(
                            color: AppColors.warning.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                          )
                        : null,
                    child: Text(
                      note,
                      style: TextStyle(
                        color: isReconcileNote
                            ? AppColors.warning
                            : AppColors.textMuted,
                        fontSize: 12,
                      ),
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

class _PhaseBadge extends StatelessWidget {
  const _PhaseBadge({required this.order});

  final TrackedOrder order;

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (order.phase) {
      OrderPhase.filled => (AppColors.statusOk, '체결'),
      OrderPhase.partiallyFilled => (AppColors.info, '부분체결'),
      OrderPhase.submitted =>
        order.awaitingReceipt
            ? (AppColors.warning, '결과 확인 중')
            : (
                AppColors.info,
                order.isReservation && !hasBrokerIdentifier(order.orderNo)
                    ? '예약 접수'
                    : '접수',
              ),
      OrderPhase.validated => (AppColors.textSecondary, '검증'),
      OrderPhase.draft => (AppColors.textMuted, '초안'),
      OrderPhase.cancelled => (AppColors.textMuted, '취소'),
      OrderPhase.rejected => (AppColors.statusError, '거부'),
      OrderPhase.expired => (AppColors.warning, '만료'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _AuditFilters extends StatelessWidget {
  const _AuditFilters({
    required this.search,
    required this.status,
    required this.side,
    required this.reservation,
    required this.onSearch,
    required this.onStatus,
    required this.onSide,
    required this.onReservation,
  });
  final TextEditingController search;
  final AuditStatus status;
  final OrderSide? side;
  final bool? reservation;
  final VoidCallback onSearch;
  final ValueChanged<AuditStatus> onStatus;
  final ValueChanged<OrderSide?> onSide;
  final ValueChanged<bool?> onReservation;
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('audit-order-search'),
          controller: search,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          textInputAction: TextInputAction.search,
          onChanged: (_) => onSearch(),
          decoration: InputDecoration(
            labelText: '주문 검색',
            hintText: '종목·주문번호·전략·거래일',
            helperText: '여러 조건은 띄어쓰기로 구분하세요.',
            helperMaxLines: 3,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '검색어 지우기',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      search.clear();
                      onSearch();
                    },
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Text('주문 상태', style: Theme.of(context).textTheme.labelMedium),
        Wrap(
          spacing: 6,
          children: [
            for (final value in AuditStatus.values)
              ChoiceChip(
                label: Text(value.label),
                selected: status == value,
                onSelected: (enabled) =>
                    onStatus(enabled ? value : AuditStatus.all),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text('매매 구분과 예약 여부', style: Theme.of(context).textTheme.labelMedium),
        Wrap(
          spacing: 6,
          children: [
            for (final direction in OrderSide.values)
              ChoiceChip(
                label: Text(direction == OrderSide.buy ? '매수만' : '매도만'),
                selected: side == direction,
                onSelected: (enabled) => onSide(enabled ? direction : null),
              ),
            for (final reserved in [true, false])
              ChoiceChip(
                label: Text(reserved ? '예약 주문' : '일반 주문'),
                selected: reservation == reserved,
                onSelected: (enabled) =>
                    onReservation(enabled ? reserved : null),
              ),
          ],
        ),
      ],
    );
  }
}
