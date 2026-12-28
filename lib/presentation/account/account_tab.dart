import '../../data/account/account_section_history.dart';
import 'package:go_router/go_router.dart';
import '../../core/date_format.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/account_reconciliation_provider.dart';
import '../../data/account/resolve_unknown_orders.dart';
import '../../domain/account/account_models.dart';
import '../../domain/account/kis_rp_guidance.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/backtest_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/currency_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/orders_provider.dart';
import '../../providers/dongpa_operating_provider.dart';
import '../../providers/broker_provider.dart';
import '../../providers/kis_funding_provider.dart';
import '../../domain/broker/broker_types.dart';
import '../shell/nav_state.dart';
import '../widgets/performance_evidence.dart';
import '../operations/pending_order_cancel_section.dart';
import '../operations/strategy_detail_screen.dart' show openStrategyDetail;
import '../theme/colors.dart';
import '../widgets/currency_toggle_button.dart';
import '../../providers/account_read_provider.dart';
import '../widgets/money_text.dart';
import '../widgets/monthly_pnl_heatmap.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';
import '../widgets/top_category_tabs.dart';

enum _AccountPnlTrendRange {
  sevenDays(label: '7일', days: 7),
  oneMonth(label: '1개월', days: 30);

  const _AccountPnlTrendRange({required this.label, required this.days});

  final String label;
  final int days;
}

final _accountPnlTrendRangeProvider = StateProvider<_AccountPnlTrendRange>(
  (_) => _AccountPnlTrendRange.sevenDays,
);

enum _AccountOrdersSubsection { orders, pnlTrend }

final _accountOrdersSubsectionProvider =
    StateProvider<_AccountOrdersSubsection>(
      (_) => _AccountOrdersSubsection.orders,
    );

void openAccountOrderHistory(BuildContext context, WidgetRef ref) {
  selectAccountOrderHistory(ref);
  context.go('/account');
}

void selectAccountOrderHistory(WidgetRef ref) {
  ref.read(accountSectionProvider.notifier).state = AccountSection.orders;
  ref.read(_accountOrdersSubsectionProvider.notifier).state =
      _AccountOrdersSubsection.orders;
}

class AccountTab extends ConsumerStatefulWidget {
  const AccountTab({super.key, this.guideSection});
  final AccountSection? guideSection;

  @override
  ConsumerState<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends ConsumerState<AccountTab>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Recheck the observation, never trigger a broker call on resume.
      ref.invalidate(accountReadProvider);
    }
  }

  late var guideSection = widget.guideSection;
  var guideOrders = _AccountOrdersSubsection.orders;

  @override
  Widget build(BuildContext context) {
    final read = ref.watch(accountReadProvider);
    ref.watch(_fundingRequestProvider);
    // 결과불명 주문 자동 해소(모듈 F 델타) — 계좌 스냅샷 로드 시 1회 트리거.
    ref.watch(unknownOrderResolutionProvider);
    final inGuide = guideSection != null;
    final AccountSection section =
        guideSection ?? ref.watch(accountSectionProvider);
    final orders = inGuide
        ? guideOrders
        : ref.watch(_accountOrdersSubsectionProvider);
    if (read.status == AccountReadStatus.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (read.status == AccountReadStatus.disconnected) return const _NoConfig();
    final data = read.snapshot;
    if (data == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                read.status == AccountReadStatus.future
                    ? '조회 시각이 현재보다 늦습니다. 기기 시각을 확인하세요.'
                    : '현재 계좌의 조회 결과를 확인할 수 없습니다.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.refresh),
                label: const Text('계좌 다시 조회'),
                onPressed: () => ref.invalidate(accountSnapshotProvider),
              ),
              TextButton(
                onPressed: () => context.go('/settings'),
                child: const Text('연결 설정 열기'),
              ),
            ],
          ),
        ),
      );
    }
    return _AccountBody(
      key: ObjectKey(data),
      status: read.status,
      snapshot: data,
      section: section,
      orders: orders,
      selectSection: (next) {
        if (inGuide) {
          setState(() => guideSection = next);
        } else {
          ref.read(accountSectionProvider.notifier).state = next;
        }
      },
      selectOrders: (next) {
        if (inGuide) {
          setState(() => guideOrders = next);
        } else {
          ref.read(_accountOrdersSubsectionProvider.notifier).state = next;
        }
      },
    );
  }
}

// ── 설정 없음 ─────────────────────────────────────────────────────────────────

class _NoConfig extends ConsumerWidget {
  const _NoConfig();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final broker = ref.watch(selectedBrokerProvider);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.account_balance_wallet_outlined,
              size: 40,
              color: AppColors.textSecondary,
            ),
            const SizedBox(height: 16),
            Text(
              '${broker.displayName} 계좌 연결',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              '계좌를 연결하면 잔고와 주문·체결 내역을 조회할 수 있습니다.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: () => context.go('/settings'),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('연결 설정 열기'),
            ),
          ],
        ),
      ),
    );
  }
}

// ── 메인 바디 ─────────────────────────────────────────────────────────────────

class _AccountBody extends ConsumerStatefulWidget {
  const _AccountBody({
    super.key,
    required this.status,
    required this.snapshot,
    required this.section,
    required this.orders,
    required this.selectSection,
    required this.selectOrders,
  });
  final AccountReadStatus status;
  final AccountSection section;
  final _AccountOrdersSubsection orders;
  final ValueChanged<AccountSection> selectSection;
  final ValueChanged<_AccountOrdersSubsection> selectOrders;

  final AccountSnapshot snapshot;

  @override
  ConsumerState<_AccountBody> createState() => _AccountBodyState();
}

class _AccountBodyState extends ConsumerState<_AccountBody> {
  Future<void> _refresh() async {
    try {
      ref.invalidate(accountSnapshotProvider);
      await ref.read(accountSnapshotProvider.future);
    } catch (_) {
      // AccountTab renders the provider's retryable error.
    }
  }

  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final config = ref.watch(activeBrokerConfigStatusProvider);
    final account = config.isLoading || config.hasError
        ? null
        : config.asData?.value;
    final ordersSubsection = widget.orders;
    return Column(
      children: [
        _AccountSectionTabs(selected: section, onChanged: widget.selectSection),
        _EnvChip(
          environment: widget.snapshot.environment,
          accountMask:
              account?.isConfigured == true &&
                  account?.brokerId == ref.watch(selectedBrokerProvider) &&
                  account?.environment == widget.snapshot.environment
              ? account?.accountMask
              : null,
          fetchedAt: widget.snapshot.fetchedAt,
          queryLabel: widget.status == AccountReadStatus.expired
              ? '오래된 조회 · 조회 전용'
              : widget.status == AccountReadStatus.current
              ? '조회'
              : AccountQueryPart.values.any(widget.snapshot.hasPart)
              ? '일부 조회 미확인'
              : '계좌 조회 실패',
          refreshing: false,
          onRefresh: _refresh,
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.accent,
            backgroundColor: AppColors.surface,
            onRefresh: _refresh,
            child: IndexedStack(
              index: AccountSection.values.indexOf(section),
              children: [
                _accountSectionList(
                  key: const PageStorageKey('account-summary-section'),
                  children: [
                    if (widget.snapshot.errors.isNotEmpty)
                      _ErrorBannerList(errors: widget.snapshot.errors),
                    if (widget.snapshot.hasPart(AccountQueryPart.balance))
                      _BalanceCard(balance: widget.snapshot.balance)
                    else
                      _LastVerifiedPart(
                        title: '잔고 확인 필요',
                        part: AccountQueryPart.balance,
                        basis: widget.snapshot,
                      ),
                  ],
                ),
                _accountSectionList(
                  key: const PageStorageKey('account-reconciliation-section'),
                  children: [
                    if (widget.status == AccountReadStatus.expired)
                      const _UnverifiedSection('조회 후 2분 경과 · 계좌를 다시 조회하세요')
                    else if (widget.status == AccountReadStatus.current)
                      _DongpaReconciliationCard(snapshot: widget.snapshot)
                    else
                      const _UnverifiedSection('계좌 대사 대기'),
                  ],
                ),
                _accountSectionList(
                  key: const PageStorageKey('account-holdings-section'),
                  children: [
                    if (!widget.snapshot.hasPart(AccountQueryPart.balance))
                      _LastVerifiedPart(
                        title: '보유 종목 확인 필요',
                        part: AccountQueryPart.balance,
                        basis: widget.snapshot,
                        holdings: true,
                      )
                    else if (widget.snapshot.balance.positions.isNotEmpty)
                      _PositionsCard(
                        positions: widget.snapshot.balance.positions,
                      )
                    else
                      const SectionCard(
                        title: '보유 종목 (0)',
                        child: Text(
                          '보유 종목 없음',
                          style: TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ),
                  ],
                ),
                _accountSectionList(
                  key: const PageStorageKey('account-orders-section'),
                  children: [
                    _AccountOrdersSubsectionTabs(
                      selected: ordersSubsection,
                      onChanged: widget.selectOrders,
                    ),
                    if (ordersSubsection ==
                        _AccountOrdersSubsection.orders) ...[
                      if (widget.snapshot.hasPart(AccountQueryPart.pending))
                        _PendingOrdersCard(
                          orders: widget.snapshot.pendingOrders,
                          readOnly: widget.status != AccountReadStatus.current,
                        )
                      else
                        _LastVerifiedPart(
                          title: '미체결 주문 확인 필요',
                          part: AccountQueryPart.pending,
                          basis: widget.snapshot,
                        ),
                      if (widget.snapshot.hasPart(AccountQueryPart.fills))
                        _FilledOrdersCard(orders: widget.snapshot.filledOrders)
                      else
                        _LastVerifiedPart(
                          title: '체결 내역 확인 필요',
                          part: AccountQueryPart.fills,
                          basis: widget.snapshot,
                        ),
                    ] else ...[
                      SectionCard(
                        title: '증권사 보유분 평가손익',
                        child: Text(
                          widget.snapshot.hasPart(AccountQueryPart.balance)
                              ? 'USD ${widget.snapshot.balance.unrealizedPnlUsd.toStringAsFixed(2)} · ${localMinuteStamp(widget.snapshot.fetchedAt)} (기기 시각)\n입출금·비용이 대조된 계좌 기간 수익률은 아직 제공하지 않습니다.'
                              : '잔고 조회 필요 · 계좌 기간 수익률 미확정',
                        ),
                      ),
                      if (account?.environment == 'real')
                        const _SettledReturnCard(),
                      const _DailyPnlTrendCard(),
                      const _MonthlyPnlHeatmapCard(),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static Widget _accountSectionList({
    required Key key,
    required List<Widget> children,
  }) {
    return ListView(
      key: key,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: children,
    );
  }
}

class _AccountSectionTabs extends StatelessWidget {
  const _AccountSectionTabs({required this.selected, required this.onChanged});

  final AccountSection selected;
  final ValueChanged<AccountSection> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('account-section-tabs'),
      color: AppColors.background,
      child: TopCategoryTabs<AccountSection>(
        items: AccountSection.values,
        selected: selected,
        labelOf: _accountSectionLabel,
        itemKeyPrefix: 'account-section-tab',
        expand: true,
        onChanged: onChanged,
      ),
    );
  }
}

String _accountSectionLabel(AccountSection section) => switch (section) {
  AccountSection.summary => '잔고',
  AccountSection.reconciliation => '동파 대사',
  AccountSection.holdings => '보유',
  AccountSection.orders => '주문/체결',
};

class _AccountOrdersSubsectionTabs extends StatelessWidget {
  const _AccountOrdersSubsectionTabs({
    required this.selected,
    required this.onChanged,
  });
  final ValueChanged<_AccountOrdersSubsection> onChanged;

  final _AccountOrdersSubsection selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('account-orders-subtabs'),
      color: AppColors.background,
      child: TopCategoryTabs<_AccountOrdersSubsection>(
        items: _AccountOrdersSubsection.values,
        selected: selected,
        labelOf: _accountOrdersSubsectionLabel,
        itemKeyPrefix: 'account-orders-subtab',
        expand: true,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        onChanged: onChanged,
      ),
    );
  }
}

String _accountOrdersSubsectionLabel(_AccountOrdersSubsection subsection) =>
    switch (subsection) {
      _AccountOrdersSubsection.orders => '주문/체결건',
      _AccountOrdersSubsection.pnlTrend => '손익추이',
    };

// ── 환경 칩 ───────────────────────────────────────────────────────────────────

class _EnvChip extends StatelessWidget {
  const _EnvChip({
    required this.environment,
    required this.fetchedAt,
    required this.queryLabel,
    required this.accountMask,
    required this.refreshing,
    required this.onRefresh,
  });
  final String environment;
  final DateTime fetchedAt;
  final String queryLabel;
  final String? accountMask;
  final bool refreshing;
  final VoidCallback onRefresh;
  @override
  Widget build(BuildContext context) {
    final label = switch (environment) {
      'mock' => '모의투자',
      'real' => '실전투자',
      _ => '환경 미확인',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusChip(
                  label: label,
                  status: environment == 'real'
                      ? ChipStatus.warn
                      : ChipStatus.neutral,
                ),
                if (accountMask != null) Text(accountMask!),
                Text(
                  '$queryLabel · ${localMinuteStamp(fetchedAt)} (기기 시각)',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: refreshing ? '계좌 조회 중' : '계좌 다시 조회',
            onPressed: refreshing ? null : onRefresh,
            icon: refreshing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
    );
  }
}

class _LastVerifiedPart extends ConsumerStatefulWidget {
  const _LastVerifiedPart({
    required this.title,
    required this.part,
    required this.basis,
    this.holdings = false,
  });
  final String title;
  final AccountQueryPart part;
  final AccountSnapshot basis;
  final bool holdings;
  @override
  ConsumerState<_LastVerifiedPart> createState() => _LastVerifiedPartState();
}

class _LastVerifiedPartState extends ConsumerState<_LastVerifiedPart> {
  bool busy = false;
  bool failed = false;
  AccountSnapshot? refreshedBasis;
  AccountSectionHistory? refreshedHistory;
  Future<void> retry() async {
    if (busy) return;
    final history = ref.read(accountSectionHistoryProvider);
    final basis = widget.basis, part = widget.part;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final repo = await ref.read(activeBrokerRepositoryProvider.future);
      if (!mounted ||
          !identical(history, ref.read(accountSectionHistoryProvider)) ||
          !identical(basis, ref.read(accountReadProvider).snapshot)) {
        return;
      }
      if (repo == null) throw StateError('계좌 연결 필요');
      await history.refresh(part, repo, basis);
      if (!mounted ||
          !identical(history, ref.read(accountSectionHistoryProvider)) ||
          !identical(basis, ref.read(accountReadProvider).snapshot)) {
        return;
      }
      refreshedBasis = basis;
      refreshedHistory = history;
    } catch (_) {
      if (mounted) failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final part = widget.part;
    final history = ref.watch(accountSectionHistoryProvider);
    final refreshed =
        identical(history, refreshedHistory) &&
        identical(widget.basis, refreshedBasis) &&
        !failed;
    final cached = history.last(part);
    final previous =
        cached?.scopeKey == widget.basis.scopeKey &&
            cached?.environment == widget.basis.environment
        ? cached
        : null;
    final stored = ref.watch(brokerObservationProvider);
    final candidate = stored.asData?.value;
    final durable =
        stored.isLoading ||
            stored.hasError ||
            candidate == null ||
            candidate.observedAt.isAfter(ref.watch(orderClockProvider)())
        ? null
        : candidate;
    final usePrevious =
        previous != null &&
        (durable == null || !previous.fetchedAt.isBefore(durable.observedAt));
    final stamp = usePrevious ? previous.fetchedAt : durable?.observedAt;
    final balance = usePrevious ? previous.balance : durable?.balance;
    final pending = usePrevious ? previous.pendingOrders : durable?.pending;
    final fills = usePrevious ? previous.filledOrders : durable?.fills;
    return SectionCard(
      title: refreshed
          ? widget.title.replaceFirst('확인 필요', '재조회 완료')
          : widget.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            stamp == null
                ? '이 계좌의 이전 정상 조회가 없습니다.'
                : '마지막 확인 ${localMinuteStamp(stamp)} (기기 시각) · 조회 전용',
          ),
          if (part == AccountQueryPart.pending && pending != null)
            _PendingOrdersCard(orders: pending, readOnly: true),
          if (part == AccountQueryPart.fills && fills != null)
            _FilledOrdersCard(orders: fills),
          if (part == AccountQueryPart.balance && balance != null)
            if (widget.holdings)
              _PositionsCard(positions: balance.positions)
            else
              Text(
                '평가액 USD ${balance.totalEvalUsd.toStringAsFixed(2)} · 보유 ${balance.positions.length}종목',
              ),
          if (refreshed) const Text('이 항목만 재조회했습니다. 전체 계좌 대사는 상단에서 다시 조회하세요.'),
          if (failed) const Text('재조회 실패 · 연결 상태를 확인하세요.'),
          TextButton(
            onPressed: busy ? null : retry,
            child: Text(busy ? '조회 중…' : '이 항목만 다시 조회'),
          ),
        ],
      ),
    );
  }
}

class _UnverifiedSection extends StatelessWidget {
  const _UnverifiedSection(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => SectionCard(
    title: title,
    child: const Text('증권사 조회가 완료되면 표시됩니다. 상단에서 계좌를 다시 조회하세요.'),
  );
}

// ── 에러 배너 ─────────────────────────────────────────────────────────────────

class _ErrorBannerList extends StatelessWidget {
  const _ErrorBannerList({required this.errors});

  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        children: errors.map((e) => _ErrorBanner(message: e)).toList(),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.statusError.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.statusError.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: AppColors.statusError,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: AppColors.statusError, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

// ── 잔고 카드 ─────────────────────────────────────────────────────────────────

// Let the amount use its own line before it runs into the label.
Widget _balanceLine(Widget label, Widget value) => Wrap(
  alignment: WrapAlignment.spaceBetween,
  crossAxisAlignment: WrapCrossAlignment.center,
  spacing: 8,
  runSpacing: 4,
  children: [label, value],
);

class _BalanceCard extends ConsumerWidget {
  const _BalanceCard({required this.balance});

  final AccountBalance balance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final hasKisKrwTotals =
        balance.totalAssetsKrw != null ||
        balance.totalEvalKrw != null ||
        balance.totalPurchaseKrw != null ||
        balance.totalDepositKrw != null;
    final isKis = ref.watch(selectedBrokerProvider) == BrokerId.kis;
    return SectionCard(
      title: '계좌 잔고',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (balance.accountTotalAssetsKrw != null) ...[
            _KisAppKrwMoneyRow(
              label: '계좌 전체자산 (결제 기준)',
              krw: balance.accountTotalAssetsKrw!,
            ),
            const SizedBox(height: 8),
          ],
          if (balance.rpAmountKrw != null) ...[
            _KisAppKrwMoneyRow(
              label: balance.rpIncludesPromissoryNotes
                  ? 'RP/발행어음 평가금액'
                  : 'RP 평가금액',
              krw: balance.rpAmountKrw!,
            ),
            if (balance.foreignRpAmountKrw != null)
              _KisAppKrwMoneyRow(
                label: '외화RP (RP 합계에 포함)',
                krw: balance.foreignRpAmountKrw!,
              ),
            const SizedBox(height: 8),
          ],
          if (balance.cmaAmountKrw != null) ...[
            _KisAppKrwMoneyRow(
              label: 'CMA 평가금액 (별도 조회 항목)',
              krw: balance.cmaAmountKrw!,
            ),
            const SizedBox(height: 8),
          ],
          for (final notice in balance.notices)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                notice,
                style: const TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ),
          if (hasKisKrwTotals) ...[
            Text(
              '한투 기준 (${currency.code})',
              style: const TextStyle(
                color: AppColors.accentLight,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            _KisAppMoneyRow(
              label: '해외주식 조회 총자산',
              usdFallback: balance.totalAssets,
              prominent: true,
            ),
            const SizedBox(height: 10),
            _KisAppMoneyRow(label: '평가금액', usdFallback: balance.totalEvalUsd),
            const SizedBox(height: 6),
            _KisAppMoneyRow(label: '매입금액', usdFallback: balance.totalPurchase),
            const SizedBox(height: 6),
            _KisAppMoneyRow(label: '총예수금', usdFallback: balance.totalDeposit),
            const Divider(height: 20, color: AppColors.border),
            _KisAppPnlRow(balance: balance),
            const SizedBox(height: 6),
            const CurrencyRateCaption(),
          ] else ...[
            _balanceLine(
              Text(
                '총자산 (${currency.code})',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
              _BrokerMoneyText(
                usd: balance.totalAssets,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            _AccountCurrencyCaption(balance: balance),
            Divider(height: 20, color: AppColors.border),
            _MoneyRow(label: '예수금', amount: balance.cashUsd),
            const SizedBox(height: 6),
            _MoneyRow(label: '평가금액', amount: balance.totalEvalUsd),
            const SizedBox(height: 6),
            _MoneyRow(
              label: '평가손익',
              amount: balance.unrealizedPnlUsd,
              colorize: true,
            ),
          ],
          if (isKis) ...[
            const Divider(height: 20, color: AppColors.border),
            Text(
              balance.cashUsdVerified
                  ? '통화별 USD 예수금: \$${balance.cashUsd.toStringAsFixed(2)}'
                  : '통화별 USD 예수금: 미확인',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const _RpFundingCheck(),
          ],
        ],
      ),
    );
  }
}

// An explicit RP inquiry belongs to exactly one refresh and configuration.
// Its panel is temporarily unmounted while the full snapshot is loading.
final _fundingRequestProvider =
    StateProvider.autoDispose<Future<AccountSnapshot?>?>((ref) {
      ref.watch(accountSectionHistoryProvider);
      return null;
    });

class _RpFundingCheck extends ConsumerWidget {
  const _RpFundingCheck();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final request = ref.watch(_fundingRequestProvider);
    final requested =
        request != null &&
        identical(request, ref.watch(accountSnapshotProvider.future)) &&
        ref.watch(accountReadProvider).current;
    final funding = requested ? ref.watch(kisFundingCheckProvider) : null;
    final isMock = ref.watch(kisConfigProvider).valueOrNull?.isMock ?? true;
    final window = KisRpServiceWindow(ref.watch(kisFundingClockProvider)());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '이 버튼은 조회만 합니다. RP를 매도하거나 예수금으로 전환하지 않습니다. 한투 앱에서 RP를 직접 매도하거나 자동 매도 완료를 확인한 뒤 조회하세요.',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        const Text(
          'USD RP 자동매매 시간 · 모두 한국시간(KST)\n'
          '자동 매수: 영업일 16:00경, 하루 1회\n'
          '자동 매도: 다음 한국 영업일 05:50경, 전액\n'
          '한투 앱/홈페이지 직접 매도: 주말·공휴일 포함 24시간, 23:30~00:10 점검시간 제외',
          style: TextStyle(fontSize: 12),
        ),
        const Text(
          kisRpDirectRedemptionAvailability,
          style: TextStyle(color: AppColors.warning, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Text(
          window.guidance,
          style: TextStyle(
            color: window.directSaleMaintenance
                ? AppColors.warning
                : AppColors.textSecondary,
            fontSize: 12,
          ),
        ),
        const Text(
          kisRpRepurchaseGuidance,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
        ),
        const ExpansionTile(
          key: PageStorageKey('account-rp-guidance'),
          tilePadding: EdgeInsets.zero,
          title: Text('RP 조건과 확인 순서', style: TextStyle(fontSize: 12)),
          children: [
            Text(
              '1. 한투 앱에서 USD 자동매매 RP 잔고와 매도 완료를 확인하세요.\n'
              '2. 동일 계좌의 USD 예수금·해외주식 주문 가능 금액을 확인하세요.\n'
              '3. 아래 조회 버튼으로 다시 확인한 뒤 동파 실제 원장을 대조하세요.\n'
              '서비스 가입: 해외증권거래 신청 위탁(01)/금융상품(21) 계좌. 신용·대출·대차약정 및 종목별증거금률 계좌는 가입 제한. 자동 매수 최소 USD 300은 자동 매수 조건이며 직접 매도 최소 금액 안내가 아닙니다.\n'
              '공식 근거: 한투 외화RP 자동매매서비스 안내(2026-10-01 기준, 2026-10-10 확인). 회사 정책에 따라 변경될 수 있습니다. 시각 안내는 실제 매도 성공의 증거가 아닙니다.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ],
        ),
        if (isMock)
          const Text(
            '모의 계좌는 RP 자산 조회를 지원하지 않습니다.',
            style: TextStyle(fontSize: 12),
          ),
        OutlinedButton.icon(
          key: const ValueKey('rp-funding-refresh'),
          onPressed: funding?.isLoading == true
              ? null
              : () {
                  ref.invalidate(kisFundingCheckProvider);
                  ref.read(_fundingRequestProvider.notifier).state = ref
                      .refresh(accountSnapshotProvider.future);
                },
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(
            funding?.isLoading == true ? '주문 없이 조회 중…' : 'USD 잔액·주문 가능 금액 조회',
          ),
        ),
        if (funding != null)
          funding.when(
            skipLoadingOnRefresh: false,
            skipLoadingOnReload: false,
            loading: () => const SizedBox.shrink(),
            error: (error, _) => Text(
              '주문 가능 금액 미확인 — ${kisFundingFailureGuidance(error)} RP 전환은 실행되지 않았습니다.',
              style: TextStyle(color: AppColors.warning, fontSize: 12),
            ),
            data: (check) => Text(
              'USD 주문 가능: \$${check.amount.orderableAmountUsd.toStringAsFixed(2)} · 최대 ${check.amount.maxOrderableQty}주\n'
              'SOXL \$${check.price.toStringAsFixed(4)} 기준 · 조회 ${KisRpServiceWindow(check.checkedAt).timeLabel}\n'
              '${kisFundingAmountGuidance(check.amount.orderableAmountUsd, check.amount.maxOrderableQty)}',
              style: TextStyle(
                color:
                    check.amount.orderableAmountUsd == 0 ||
                        check.amount.maxOrderableQty == 0
                    ? AppColors.warning
                    : AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }
}

class _KisAppMoneyRow extends ConsumerWidget {
  const _KisAppMoneyRow({
    required this.label,
    required this.usdFallback,
    this.prominent = false,
  });

  final String label;
  final double usdFallback;
  final bool prominent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    final value = formatUsdForCurrency(
      usdFallback,
      currency,
      usdKrwRate: usdKrwRate,
    );
    return _balanceLine(
      Text(
        label,
        style: TextStyle(
          color: prominent ? AppColors.textPrimary : AppColors.textSecondary,
          fontSize: prominent ? 15 : 13,
          fontWeight: prominent ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      Text(
        value,
        style: TextStyle(
          color: AppColors.textPrimary,
          fontSize: prominent ? 22 : 14,
          fontWeight: prominent ? FontWeight.bold : FontWeight.w600,
        ),
      ),
    );
  }
}

class _KisAppKrwMoneyRow extends StatelessWidget {
  const _KisAppKrwMoneyRow({required this.label, required this.krw});

  final String label;
  final double krw;

  @override
  Widget build(BuildContext context) {
    return _balanceLine(
      Text(
        label,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      Text(
        formatKrw(krw),
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _KisAppPnlRow extends ConsumerWidget {
  const _KisAppPnlRow({required this.balance});

  final AccountBalance balance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final pnlUsd = balance.unrealizedPnlUsd;
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    final showKrw = currency == DisplayCurrency.krw;
    final basis = showKrw ? pnlUsd * usdKrwRate : pnlUsd;
    final color = basis >= 0 ? AppColors.sell : AppColors.buy;
    final pct = balance.unrealizedPnlPct;
    final amount = showKrw
        ? _formatSignedKrw(pnlUsd * usdKrwRate)
        : _formatSignedUsd(pnlUsd);
    final value = pct == null ? amount : '$amount (${_formatSignedPct(pct)})';
    return _balanceLine(
      const Text(
        '평가손익',
        style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
      ),
      Text(
        value,
        key: const ValueKey('account-kis-app-pnl'),
        style: TextStyle(
          color: color,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ── 일별 손익 추이 ─────────────────────────────────────────────────────────────

class _SettledReturnCard extends ConsumerWidget {
  const _SettledReturnCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final point = ref.watch(dongpaOperatingCheckpointProvider);
    final day = point.isLoading ? null : point.asData?.value?.settledReturn;
    return SectionCard(
      title: '실제 동파 일말 정산',
      child: Text(
        day == null
            ? (point.hasError
                  ? '확정 원장 조회 실패'
                  : point.isLoading
                  ? '조회 중…'
                  : '확정된 일말 정산 없음')
            : '미국 ${displayTradingDate(day.date)} · 실현손익 USD ${day.realized} · 당일 비용 USD ${day.fees}',
      ),
    );
  }
}

class _DailyPnlTrendCard extends ConsumerWidget {
  const _DailyPnlTrendCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(_accountPnlTrendRangeProvider);
    final state = ref.watch(dongpaStateProvider);

    return SectionCard(
      title: '동파 전략 계산 손익',
      trailing: _PnlTrendRangeSelector(selected: range),
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: state.when(
        data: (value) => _DailyPnlTrendContent(state: value, range: range),
        loading: () => const SizedBox(
          height: 144,
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
        error: (_, _) => const SizedBox(
          height: 96,
          child: Center(
            child: Text(
              '불러오는 중…',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
          ),
        ),
      ),
    );
  }
}

// ── 월별 손익 캘린더 히트맵 ────────────────────────────────────────────────────

class _MonthlyPnlHeatmapCard extends ConsumerWidget {
  const _MonthlyPnlHeatmapCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(dailyPerformanceHistoryProvider);
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;

    return SectionCard(
      title: '동파 전략 계산 손익 캘린더',
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: history.when(
        skipLoadingOnRefresh: false,
        skipLoadingOnReload: false,
        skipError: false,
        data: (rows) {
          final dailyPnl = dailyPnlFromHistory(rows);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (rows.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    performanceEvidenceLabel(rows.last),
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ),
              if (dailyPnl.isEmpty)
                const SizedBox(
                  height: 96,
                  child: Center(
                    child: Text(
                      '손익 기록 없음',
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                  ),
                )
              else
                MonthlyPnlHeatmap(
                  key: const ValueKey('account-monthly-pnl-heatmap'),
                  dailyPnl: dailyPnl,
                  formatPnl: (v) => _formatSignedUsdForCurrency(
                    v,
                    currency,
                    usdKrwRate: usdKrwRate,
                  ),
                ),
            ],
          );
        },
        loading: () => const SizedBox(
          height: 96,
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
        error: (_, _) => Column(
          children: [
            const Text('모의 성과 기록을 읽지 못했습니다.'),
            TextButton(
              onPressed: () => ref.invalidate(dailyPerformanceHistoryProvider),
              child: const Text('성과 다시 읽기'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PnlTrendRangeSelector extends ConsumerWidget {
  const _PnlTrendRangeSelector({required this.selected});

  final _AccountPnlTrendRange selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final range in _AccountPnlTrendRange.values) ...[
          TopCategoryTab(
            key: ValueKey('account-pnl-trend-range-${range.name}'),
            label: range.label,
            selected: selected == range,
            height: 28,
            minWidth: 48,
            onTap: () =>
                ref.read(_accountPnlTrendRangeProvider.notifier).state = range,
          ),
          if (range != _AccountPnlTrendRange.values.last)
            const SizedBox(width: 4),
        ],
      ],
    );
  }
}

class _DailyPnlTrendContent extends ConsumerWidget {
  const _DailyPnlTrendContent({required this.state, required this.range});

  final DongpaState state;
  final _AccountPnlTrendRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    final points = _buildDailyPnlTrendPoints(state.records, range.days);

    if (points.isEmpty) {
      return const SizedBox(
        height: 120,
        child: Center(
          child: Text(
            '손익 기록 없음',
            style: TextStyle(color: AppColors.textMuted, fontSize: 13),
          ),
        ),
      );
    }

    final latest = points.last.pnl;
    final period = points.fold<double>(0, (sum, point) => sum + point.pnl);
    final latestColor = latest >= 0 ? AppColors.positive : AppColors.negative;
    final periodColor = period >= 0 ? AppColors.positive : AppColors.negative;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _TrendSummaryBlock(
                label: '오늘 손익',
                value: _formatSignedUsdForCurrency(
                  latest,
                  currency,
                  usdKrwRate: usdKrwRate,
                ),
                color: latestColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _TrendSummaryBlock(
                label: '${range.label} 합계',
                value: _formatSignedUsdForCurrency(
                  period,
                  currency,
                  usdKrwRate: usdKrwRate,
                ),
                color: periodColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          key: const ValueKey('account-daily-pnl-trend-chart'),
          height: 148,
          child: _DailyPnlTrendChart(
            points: points,
            currency: currency,
            usdKrwRate: usdKrwRate,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${points.first.date} ~ ${points.last.date}',
          key: const ValueKey('account-daily-pnl-trend-caption'),
          style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        _DailyPnlTrendTable(
          points: points,
          currency: currency,
          usdKrwRate: usdKrwRate,
        ),
      ],
    );
  }
}

class _DailyPnlTrendTable extends StatelessWidget {
  const _DailyPnlTrendTable({
    required this.points,
    required this.currency,
    required this.usdKrwRate,
  });

  final List<_DailyPnlTrendPoint> points;
  final DisplayCurrency currency;
  final double usdKrwRate;

  @override
  Widget build(BuildContext context) {
    final rows = points.reversed.toList(growable: false);
    return Container(
      key: const ValueKey('account-daily-pnl-trend-table'),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          const _DailyPnlTrendTableHeader(),
          for (var index = 0; index < rows.length; index++) ...[
            Divider(height: 1, color: AppColors.border),
            _DailyPnlTrendTableRow(
              point: rows[index],
              currency: currency,
              usdKrwRate: usdKrwRate,
            ),
          ],
        ],
      ),
    );
  }
}

class _DailyPnlTrendTableHeader extends StatelessWidget {
  const _DailyPnlTrendTableHeader();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '일자',
              style: TextStyle(
                color: AppColors.textMuted,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Text(
            '손익',
            style: TextStyle(
              color: AppColors.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _DailyPnlTrendTableRow extends StatelessWidget {
  const _DailyPnlTrendTableRow({
    required this.point,
    required this.currency,
    required this.usdKrwRate,
  });

  final _DailyPnlTrendPoint point;
  final DisplayCurrency currency;
  final double usdKrwRate;

  @override
  Widget build(BuildContext context) {
    final color = point.pnl >= 0 ? AppColors.positive : AppColors.negative;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: [
          Expanded(
            child: Text(
              point.date,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            _formatSignedUsdForCurrency(
              point.pnl,
              currency,
              usdKrwRate: usdKrwRate,
            ),
            textAlign: TextAlign.end,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _TrendSummaryBlock extends StatelessWidget {
  const _TrendSummaryBlock({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _DailyPnlTrendChart extends StatelessWidget {
  const _DailyPnlTrendChart({
    required this.points,
    required this.currency,
    required this.usdKrwRate,
  });

  final List<_DailyPnlTrendPoint> points;
  final DisplayCurrency currency;
  final double usdKrwRate;

  @override
  Widget build(BuildContext context) {
    final spots = [
      for (var i = 0; i < points.length; i++)
        FlSpot(i.toDouble(), points[i].pnl),
    ];
    final ys = points.map((point) => point.pnl);
    final minY = ys.reduce((a, b) => a < b ? a : b);
    final maxY = ys.reduce((a, b) => a > b ? a : b);
    final extent = [
      minY.abs(),
      maxY.abs(),
      1.0,
    ].reduce((a, b) => a > b ? a : b);
    final yPad = extent * 0.12;

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (points.length - 1).toDouble(),
        minY: minY < 0 ? minY - yPad : -yPad,
        maxY: maxY > 0 ? maxY + yPad : yPad,
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          getDrawingHorizontalLine: (value) => FlLine(
            color: value == 0
                ? AppColors.textMuted.withValues(alpha: 0.7)
                : AppColors.border,
            strokeWidth: value == 0 ? 1 : 0.5,
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 56,
              getTitlesWidget: (value, _) => Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  formatCompactUsdForCurrency(
                    value,
                    currency,
                    usdKrwRate: usdKrwRate,
                  ),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 9,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: _bottomTitleInterval(points.length),
              getTitlesWidget: (value, _) {
                final index = value.round();
                if (index < 0 || index >= points.length) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _shortDate(points[index].date),
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 9,
                    ),
                  ),
                );
              },
            ),
          ),
          rightTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
          topTitles: const AxisTitles(
            sideTitles: SideTitles(showTitles: false),
          ),
        ),
        borderData: FlBorderData(
          show: true,
          border: const Border(
            bottom: BorderSide(color: AppColors.border, width: 0.5),
            left: BorderSide(color: AppColors.border, width: 0.5),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: false,
            color: AppColors.accentLight,
            barWidth: 1.5,
            dotData: FlDotData(
              show: points.length <= 10,
              getDotPainter: (spot, _, _, _) => FlDotCirclePainter(
                radius: 2.5,
                color: spot.y >= 0 ? AppColors.positive : AppColors.negative,
                strokeWidth: 0,
              ),
            ),
            belowBarData: BarAreaData(
              show: true,
              color: AppColors.accentLight.withValues(alpha: 0.06),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (spots) => [
              for (final s in spots)
                LineTooltipItem(
                  s.spotIndex < 0 || s.spotIndex >= points.length
                      ? formatCompactUsdForCurrency(
                          s.y,
                          currency,
                          usdKrwRate: usdKrwRate,
                        )
                      : '${_shortDate(points[s.spotIndex].date)}\n${formatCompactUsdForCurrency(s.y, currency, usdKrwRate: usdKrwRate)}',
                  const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          getTouchedSpotIndicator: (barData, indicators) => indicators
              .map(
                (i) => TouchedSpotIndicatorData(
                  const FlLine(color: AppColors.border, strokeWidth: 1),
                  FlDotData(
                    getDotPainter: (spot, percent, bar, index) =>
                        FlDotCirclePainter(
                          radius: 3,
                          color: AppColors.accentLight,
                          strokeWidth: 0,
                        ),
                  ),
                ),
              )
              .toList(),
        ),
      ),
    );
  }
}

class _DailyPnlTrendPoint {
  const _DailyPnlTrendPoint({required this.date, required this.pnl});

  final String date;
  final double pnl;
}

List<_DailyPnlTrendPoint> _buildDailyPnlTrendPoints(
  List<DongpaBoardRow> records,
  int maxDays,
) {
  final rows = records.where((row) => row.closePrice != null).toList();
  if (rows.length < 2) return const [];

  final start = (rows.length - maxDays).clamp(1, rows.length - 1);
  final points = <_DailyPnlTrendPoint>[];
  for (var i = start; i < rows.length; i++) {
    points.add(
      _DailyPnlTrendPoint(
        date: rows[i].date,
        pnl: rows[i].totalAssets - rows[i - 1].totalAssets,
      ),
    );
  }
  return points;
}

double _bottomTitleInterval(int count) {
  if (count <= 7) return 1;
  if (count <= 15) return 3;
  return 7;
}

String _shortDate(String date) {
  if (date.length < 10) return date;
  return '${date.substring(5, 7)}/${date.substring(8, 10)}';
}

String _formatSignedKrw(double amount) {
  final sign = amount >= 0 ? '+' : '';
  return '$sign${formatKrw(amount)}';
}

String _formatSignedUsd(double amount) {
  final sign = amount >= 0 ? '+' : '';
  return '$sign\$${amount.toStringAsFixed(2)}';
}

String _formatSignedUsdForCurrency(
  double amountUsd,
  DisplayCurrency currency, {
  double usdKrwRate = fallbackUsdKrwRate,
}) {
  if (currency == DisplayCurrency.krw) {
    final amountKrw = displayAmountFromUsd(
      amountUsd,
      currency,
      usdKrwRate: usdKrwRate,
    );
    final sign = amountKrw >= 0 ? '+' : '';
    return '$sign${formatKrw(amountKrw)}';
  }
  return _formatSignedUsd(amountUsd);
}

String _formatSignedPct(double pct) {
  final sign = pct >= 0 ? '+' : '';
  return '$sign${pct.toStringAsFixed(2)}%';
}

class _MoneyRow extends StatelessWidget {
  const _MoneyRow({
    required this.label,
    required this.amount,
    this.colorize = false,
  });

  final String label;
  final double amount;
  final bool colorize;

  @override
  Widget build(BuildContext context) {
    return _balanceLine(
      Text(
        label,
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
      ),
      _BrokerMoneyText(
        usd: amount,
        colorize: colorize,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _BrokerMoneyText extends ConsumerWidget {
  const _BrokerMoneyText({
    required this.usd,
    this.style,
    this.colorize = false,
  });

  final double usd;
  final TextStyle? style;
  final bool colorize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    final amount = displayAmountFromUsd(usd, currency, usdKrwRate: usdKrwRate);
    Color? color;
    if (colorize) {
      if (amount > 0) color = AppColors.positive;
      if (amount < 0) color = AppColors.negative;
    }
    final text = formatUsdForCurrency(usd, currency, usdKrwRate: usdKrwRate);
    return Text(
      text,
      style: (style ?? const TextStyle()).copyWith(
        color: color ?? style?.color,
      ),
    );
  }
}

class _AccountCurrencyCaption extends ConsumerWidget {
  const _AccountCurrencyCaption({required this.balance});

  final AccountBalance balance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currency = ref.watch(displayCurrencyProvider);
    if (currency == DisplayCurrency.usd) return const SizedBox.shrink();
    return const CurrencyRateCaption();
  }
}

String _formatSignedBrokerMoney({
  required double usd,
  required bool showKrw,
  required double usdKrwRate,
}) {
  if (showKrw) {
    final amount = usd * usdKrwRate;
    final sign = amount >= 0 ? '+' : '';
    return '$sign${formatKrw(amount)}';
  }
  final sign = usd >= 0 ? '+' : '';
  return '$sign\$${usd.toStringAsFixed(2)}';
}

// ── 동파 대사 카드 ─────────────────────────────────────────────────────────────

class _DongpaReconciliationCard extends ConsumerWidget {
  const _DongpaReconciliationCard({required this.snapshot});

  final AccountSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref
        .watch(dongpaStateProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);

    final localSoxlOrders = (state?.orderLines ?? <DongpaOrderLine>[])
        .where((line) => line.qty > 0)
        .toList(growable: false);
    final reconciliation = ref.watch(dongpaAccountReconciliationViewProvider);
    final adjust = TextButton.icon(
      icon: const Icon(Icons.fact_check_outlined),
      label: const Text('전략에서 실제 회차·잔액 조정'),
      onPressed: () =>
          openStrategyDetail(context, ref, 'dongpa_soxl', initialSegment: 1),
    );
    if (reconciliation == null) {
      return SectionCard(
        title: '동파 대사',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '실제 회차·잔액을 먼저 확인하세요. 시뮬레이션 보유와 미전송 주문은 실계좌 대사 대상이 아닙니다.',
            ),
            if (snapshot.environment == 'real') adjust,
          ],
        ),
      );
    }
    final unknownOrderSummary = summarizeUnknownOrders(
      ref
          .watch(trackedOrdersProvider)
          .maybeWhen(data: (value) => value, orElse: () => const []),
    );

    return SectionCard(
      title: '동파 대사',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ReconciliationStatusRow(
            label: 'SOXL 수량 대사',
            ok: reconciliation.holdingQtyMatched,
            value: reconciliation.holdingComparisonAvailable
                ? '실제 원장 ${reconciliation.localHoldingQty}주 · 계좌 ${reconciliation.accountHoldingQty}주 · 차이 ${reconciliation.holdingQtyDiff}'
                : '새 체결·회차를 확인하고 실제 원장을 확정하세요',
          ),
          const Divider(height: 18, color: AppColors.border),
          _ReconciliationStatusRow(
            label: '미체결 주문 대사',
            ok: reconciliation.pendingOrdersMatched,
            value:
                '로컬 ${reconciliation.localOrderCount}개 · 계좌 ${reconciliation.accountPendingOrderCount}개 · 매칭 ${reconciliation.matchedOrderCount}개',
          ),
          const Divider(height: 18, color: AppColors.border),
          _ReconciliationStatusRow(
            label: '자산 비교',
            ok: !reconciliation.assetsCompared || reconciliation.assetsMatched,
            value: '전략 자산과 계좌 전체자산을 직접 비교하지 않습니다',
          ),
          if (unknownOrderSummary.candidateCount > 0) ...[
            const Divider(height: 18, color: AppColors.border),
            _ReconciliationPlainRow(
              '결과불명 주문',
              '${unknownOrderSummary.candidateCount}건 → 해소 ${unknownOrderSummary.resolvedCount}건',
            ),
          ],
          const Divider(height: 18, color: AppColors.border),
          if (snapshot.environment == 'real') adjust,
          _ReconciliationPlainRow('실제 원장 기준일', reconciliation.basisAsOf ?? '-'),
          const SizedBox(height: 6),
          _ReconciliationPlainRow(
            '예약/손절 확인',
            _reservationSummary(state?.orderLines ?? []),
          ),
          if (localSoxlOrders.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              '시뮬레이션 주문 후보 (미전송)',
              style: TextStyle(
                color: AppColors.accentLight,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            for (final line in localSoxlOrders)
              _LocalOrderCandidateRow(line: line),
          ],
        ],
      ),
    );
  }
}

class _ReconciliationStatusRow extends StatelessWidget {
  const _ReconciliationStatusRow({
    required this.label,
    required this.ok,
    required this.value,
  });

  final String label;
  final bool ok;
  final String value;

  @override
  Widget build(BuildContext context) {
    final color = ok ? AppColors.statusOk : AppColors.warning;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          ok ? Icons.check_circle_outline : Icons.info_outline,
          color: color,
          size: 18,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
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

class _ReconciliationPlainRow extends StatelessWidget {
  const _ReconciliationPlainRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        Text(
          value,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _LocalOrderCandidateRow extends StatelessWidget {
  const _LocalOrderCandidateRow({required this.line});

  final DongpaOrderLine line;

  @override
  Widget build(BuildContext context) {
    final isBuy = line.orderType.startsWith('BUY');
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          _SideTag(label: isBuy ? '매수' : '매도', color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'SOXL ${_orderMethod(line.orderType)} \$${line.price.toStringAsFixed(2)} × ${line.qty}주',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            line.sourceDate,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

String _orderMethod(String orderType) =>
    orderType.endsWith('MOC') ? 'MOC' : 'LOC';

String _reservationSummary(List<DongpaOrderLine> lines) {
  final moc = lines.where((line) => line.orderType == 'SELL_MOC').length;
  final reservations = lines
      .where((line) => line.reservationDate != null)
      .length;
  if (moc == 0 && reservations == 0) return '대상 없음';
  return 'MOC $moc개 · 예약 $reservations개';
}

// ── 포지션 카드 ───────────────────────────────────────────────────────────────

class _PositionsCard extends StatelessWidget {
  const _PositionsCard({required this.positions});

  final List<Position> positions;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '보유 종목 (${positions.length})',
      child: Column(
        children: [
          for (var i = 0; i < positions.length; i++) ...[
            _PositionRow(position: positions[i]),
            if (i < positions.length - 1)
              Divider(height: 1, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

class _PositionRow extends ConsumerWidget {
  const _PositionRow({required this.position});

  final Position position;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final displayCurrency = ref.watch(displayCurrencyProvider);
    final usdKrwRate = ref.watch(usdKrwRateProvider).rate;
    final pnlBasis = displayCurrency == DisplayCurrency.krw
        ? position.pnlUsd * usdKrwRate
        : position.pnlUsd;
    final pnlColor = pnlBasis >= 0 ? AppColors.positive : AppColors.negative;
    final pctSign = position.pnlPct >= 0 ? '+' : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  position.symbol,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${position.exchange}  ${position.qty}주  평균 \$${position.avgPrice.toStringAsFixed(2)}',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _BrokerMoneyText(
                usd: position.evalUsd,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_formatSignedBrokerMoney(usd: position.pnlUsd, showKrw: displayCurrency == DisplayCurrency.krw, usdKrwRate: usdKrwRate)}  ($pctSign${position.pnlPct.toStringAsFixed(2)}%)',
                style: TextStyle(color: pnlColor, fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── 미체결 주문 카드 ──────────────────────────────────────────────────────────

class _PendingOrdersCard extends StatelessWidget {
  const _PendingOrdersCard({required this.orders, this.readOnly = false});
  final bool readOnly;

  final List<PendingOrder> orders;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '미체결 주문 (${orders.length})',
      child: orders.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '미체결 주문 없음',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < orders.length; i++) ...[
                  _PendingRow(order: orders[i], readOnly: readOnly),
                  if (i < orders.length - 1)
                    Divider(height: 1, color: AppColors.border),
                ],
              ],
            ),
    );
  }
}

String _brokerTime(String value) {
  final digits = RegExp(r'^(\d{2})(\d{2})(\d{2})$').firstMatch(value);
  if (digits != null) return '${digits[1]}:${digits[2]}:${digits[3]}';
  return value.trim().isEmpty ? '미확인' : value;
}

class _PendingRow extends StatelessWidget {
  const _PendingRow({required this.order, required this.readOnly});
  final bool readOnly;

  final PendingOrder order;

  @override
  Widget build(BuildContext context) {
    final isBuy = order.side == 'buy';
    final sideColor = isBuy ? AppColors.buy : AppColors.sell;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _SideTag(label: isBuy ? '매수' : '매도', color: sideColor),
              Text(
                order.symbol,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                order.exchange,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '잔여 ${order.remainingQty}주 / 주문 ${order.qty}주 · USD ${order.price.toStringAsFixed(2)}',
          ),
          Text(
            '미국 거래일 ${displayTradingDate(order.tradingDate)} · 증권사 시각 ${_brokerTime(order.orderTime)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (order.orderNo.isNotEmpty)
            SelectableText(
              '원주문 ${order.orderNo}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (!readOnly && order.orderNo.isNotEmpty)
            PendingOrderCancelSection.forAccount(
              order,
              key: ValueKey((order.tradingDate, order.orderNo, order.symbol)),
            ),
        ],
      ),
    );
  }
}

// ── 체결 내역 카드 ────────────────────────────────────────────────────────────

class _FilledOrdersCard extends StatelessWidget {
  const _FilledOrdersCard({required this.orders});

  final List<FilledOrder> orders;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '체결 내역 (최근 30일 · 전체 ${orders.length}건)',
      child: orders.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '체결 내역 없음',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < orders.length; i++) ...[
                  _FilledRow(order: orders[i]),
                  if (i < orders.length - 1)
                    Divider(height: 1, color: AppColors.border),
                ],
              ],
            ),
    );
  }
}

class _FilledRow extends StatelessWidget {
  const _FilledRow({required this.order});

  final FilledOrder order;

  @override
  Widget build(BuildContext context) {
    final isBuy = order.side == 'buy';
    final sideColor = isBuy ? AppColors.buy : AppColors.sell;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _SideTag(label: isBuy ? '매수' : '매도', color: sideColor),
              Text(
                order.symbol,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                order.exchange,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '체결 ${order.filledQty}주 / 주문 ${order.ordQty}주 · USD ${order.filledPrice.toStringAsFixed(2)}',
          ),
          Text(
            '미국 거래일 ${displayTradingDate(order.tradingDate)} · 증권사 시각 ${_brokerTime(order.orderTime)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (order.orderNo.isNotEmpty)
            SelectableText(
              '원주문 ${order.orderNo}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

// ── 공용: 매수/매도 태그 ──────────────────────────────────────────────────────

class _SideTag extends StatelessWidget {
  const _SideTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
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
    );
  }
}
