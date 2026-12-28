import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/broker_provider.dart';
import '../../providers/account_display_provider.dart';
import '../../data/notifications/notification_navigation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'order_lifecycle_card.dart';
import 'broker_observation_card.dart';

import '../dashboard/dashboard_tab.dart';
import '../design_system/ds_components.dart';
import '../operations/decision_history_card.dart';
import '../widgets/workspace_heading.dart';

class ReviewTab extends ConsumerWidget {
  const ReviewTab({
    super.key,
    this.section,
    this.unconfirmed = false,
    this.orderId,
    this.dongpaDay,
    this.noticeScope,
    this.fromAccount = false,
    this.noticeOrders = const [],
  });
  final String? section, orderId, noticeScope, dongpaDay;
  final List<String> noticeOrders;
  final bool unconfirmed, fromAccount;
  int get _section => switch (section) {
    'orders' => 1,
    'performance' => 2,
    _ => 0,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final display = _section == 1 ? ref.watch(accountDisplayProvider) : null;
    final scope = noticeScope == null
        ? null
        : ref.watch(orderAccountScopeProvider);
    final key =
        scope?.isLoading == false &&
            scope?.hasError == false &&
            display?.scope?.key == scope?.asData?.value?.key
        ? display?.scope?.key
        : null;
    final matches =
        (!fromAccount && noticeScope == null) ||
        (key != null &&
            notificationScope(key) == noticeScope &&
            noticeOrders.isNotEmpty &&
            noticeOrders.every((id) => id.trim().isNotEmpty) &&
            (!fromAccount || noticeOrders.length == 1));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: DsSegmentedTabs(
            items: const ['결정 이력', '실행 감사', '계산 성과'],
            selectedIndex: _section,
            onChanged: (value) {
              if (value == _section) return;
              context.go(switch (value) {
                1 => '/dashboard?section=orders',
                2 => '/dashboard?section=performance',
                _ => '/dashboard',
              });
            },
          ),
        ),
        Expanded(
          child: switch (_section) {
            0 => ListView(
              children: const [
                WorkspaceHeading(
                  title: '결정을 돌아보기',
                  description: '큰루프의 배분 승인·거부와 위험 수준 변경 이력입니다.',
                ),
                DecisionHistoryCard(alwaysVisible: true, expandedHistory: true),
              ],
            ),
            1 => ListView(
              children: [
                const WorkspaceHeading(
                  title: '실행을 확인하기',
                  description: '선택한 계좌의 주문 저널과 브로커 관측 기록입니다.',
                ),
                if (!matches)
                  ListTile(
                    title: Text(
                      scope?.isLoading == true ||
                              display?.visibility == AccountVisibility.checking
                          ? (fromAccount ? '대사 계좌 확인 중…' : '알림 계좌 확인 중…')
                          : fromAccount
                          ? '현재 계좌에서 이 주문을 확인할 수 없습니다.'
                          : '이 알림은 다른 계좌의 주문 기록입니다.',
                    ),
                    subtitle: Text(
                      fromAccount
                          ? '계좌에서 동파 대사를 다시 확인하세요.'
                          : '해당 증권사·환경·계좌를 선택한 뒤 알림을 다시 여세요.',
                    ),
                  )
                else
                  OrderLifecycleCard(
                    key: ValueKey((
                      orderId,
                      unconfirmed,
                      dongpaDay,
                      noticeScope,
                      fromAccount,
                      noticeOrders.join('|'),
                    )),
                    noticeOrders: noticeScope == null || fromAccount
                        ? const []
                        : noticeOrders,
                    showEmpty: true,
                    orderId: fromAccount ? noticeOrders.single : orderId,
                    dongpaDay: dongpaDay,
                    initialUnconfirmed: unconfirmed,
                  ),
                if (!fromAccount &&
                    noticeScope == null &&
                    dongpaDay == null &&
                    display?.connected == true)
                  BrokerObservationCard(key: ObjectKey(display!.scope)),
              ],
            ),
            _ => const Column(
              children: [
                Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('동파 SOXL 계산 원장 기준 · 실제 계좌 수익률과 다를 수 있습니다.'),
                ),
                Expanded(child: DashboardTab()),
              ],
            ),
          },
        ),
      ],
    );
  }
}
