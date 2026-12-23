import 'package:timezone/timezone.dart' as tz;
import '../core/time.dart';
import '../data/operations/operation_audit_store.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/date_format.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../core/error.dart';
import '../core/logger.dart';
import '../data/dongpa/dongpa_operating_store.dart';
import '../data/orders/order_execution_policy_store.dart';
import '../data/strategy/strategy_settings_store.dart';
import '../domain/orders/order_execution_policy.dart';
import '../domain/orders/manual_order_approval.dart';
import '../domain/orders/order_lifecycle.dart';
import 'broker_provider.dart';
import 'orders_provider.dart';
import 'dongpa_provider.dart';
import 'dongpa_operating_provider.dart';
import 'dongpa_close_provider.dart';
import 'regime_provider.dart';

final orderExecutionPolicyStoreProvider = Provider(
  (ref) => OrderExecutionPolicyStore(
    ref.watch(dongpaOperatingStoreProvider).database,
  ),
);
final dailyOrderEventsProvider = FutureProvider.autoDispose.family((
  ref,
  DateTime day,
) {
  ref.watch(dongpaAutomationProvider);
  return ref
      .watch(operationAuditStoreProvider)
      .orderEvents(
        tz.TZDateTime(etZone, day.year, day.month, day.day),
        tz.TZDateTime(etZone, day.year, day.month, day.day + 1),
      );
});

final dailyOrderUsageProvider = FutureProvider.autoDispose
    .family<DailyOrderUsage, String>((ref, date) async {
      final account = ref.watch(orderAccountScopeProvider.future);
      final policyStore = ref.watch(orderExecutionPolicyStoreProvider);
      ref.watch(trackedOrdersProvider);
      final scope = await account;
      if (scope == null) throw const BusinessError('계좌를 확인하세요.');
      return readDailyOrderUsage(await policyStore.database(), scope.key, date);
    });

final dongpaAutomationProvider =
    StateNotifierProvider<DongpaAutomationController, DongpaCloseView>((ref) {
      ref.watch(orderAccountScopeProvider);
      ref.watch(dongpaEffectiveConfigProvider);
      ref.watch(strategyRunStatesProvider);
      ref.watch(strategyAllocationsProvider);
      final policies = ref.watch(orderExecutionPolicyStoreProvider);
      late DongpaAutomationController controller;
      controller = DongpaAutomationController(policies, (active) async {
        final policy = controller.policy;
        if (policy == null ||
            controller.policyId == null ||
            controller.sessionId == null) {
          throw const BusinessError('자동 주문 정책을 먼저 승인하세요.');
        }
        final scope = await ref.read(orderAccountScopeProvider.future);
        if (scope?.key != policy.scope || !active()) {
          throw const BusinessError('계좌/자동 주문 세션이 변경되었습니다.');
        }
        await policies.checkActive(
          policy.scope,
          controller.policyId!,
          controller.sessionId!,
        );
        final now = ref.read(orderClockProvider)();
        final today = dateCompact(now);
        if (today.compareTo(policy.lastDate) > 0) {
          throw const BusinessError('자동 주문 승인 기간이 종료되었습니다.');
        }
        if (today.compareTo(policy.firstDate) < 0) return '자동 주문 승인 시작일 대기';
        if (await ref.read(haltSwitchProvider).isTripped()) {
          throw const BusinessError('HALT 상태입니다. 자동 주문을 중단합니다.');
        }
        final states = await ref.read(strategyRunStatesProvider.future);
        if (strategyRunModeOf(states, 'dongpa_soxl') != 'operating') {
          throw const BusinessError('SOXL 동파 실전 운용 활성화가 필요합니다.');
        }
        if (states.any(
          (s) => s.strategyId != 'dongpa_soxl' && s.mode == 'operating',
        )) {
          throw const BusinessError(
            '다른 전략이 실전 운용 중입니다. 계좌 공통 자동 실행 정책을 먼저 확인하세요.',
          );
        }
        final store = ref.read(dongpaOperatingStoreProvider);
        final config = await ref.read(dongpaEffectiveConfigProvider.future);
        if (operatingDigest(config.toJson()) != policy.configHash) {
          throw const BusinessError('승인 후 동파 설정이 변경되었습니다.');
        }
        final basis = await store.closeBasis(config);
        if (basis != null) return runDongpaClose(ref, active);
        if (now.hour * 60 + now.minute <
            NyseCalendarStore.closeMinute(now) - 20) {
          return '정규장 마감 20분 전 주문 확인 대기 · 앱을 실행 상태로 유지하세요.';
        }
        await runDongpaClose(ref, active);
        final checkpoint = await store.latest();
        if (checkpoint != null && checkpoint.state.asOf.compareTo(today) >= 0) {
          return '오늘 일말 확정 완료 · 다음 거래일 주문 시각을 기다립니다.';
        }
        final repository = await ref.read(
          activeBrokerRepositoryProvider.future,
        );
        if (repository == null || repository.isMock) {
          throw const BusinessError('실제 계좌가 연결되지 않았습니다.');
        }
        final report = await ref
            .read(orderReconciliationServiceProvider)
            .run(repository, force: true);
        if (report == null || report.queryFailed || report.requiresHalt) {
          throw const BusinessError('계좌 대사를 완료할 수 없어 자동 주문을 중단합니다.');
        }
        ref.invalidate(dongpaNowProvider);
        ref.invalidate(dongpaPriceDataProvider);
        final plan = await prepareDongpaOperatingPlan(ref, store);
        if (plan.tradingDate != today) return '다음 거래일 주문 대기';
        final allocation = (await ref.read(
          strategyAllocationsProvider.future,
        )).where((a) => a.strategyId == 'dongpa_soxl').single;
        if (!allocation.enabled) {
          throw const BusinessError('큰루프의 동파 자산 배정이 비활성입니다.');
        }
        final gateway = await ref.read(
          orderSubmissionRepositoryProvider('dongpa_soxl').future,
        );
        if (gateway == null ||
            gateway.isMock ||
            gateway is! ManualOrderSubmission) {
          throw const BusinessError('승인 기록을 지원하는 실전 제출 경로가 없습니다.');
        }
        final db = await store.database();
        final linked = await db.query(
          'dongpa_operating_order_links',
          where: 'scope = ? AND trading_date = ?',
          whereArgs: [policy.scope, today],
        );
        final used = linked.map((r) => r['line_id']).toSet();
        final suppressed = await db.query(
          'dongpa_line_dispositions',
          where: 'scope = ? AND trading_date = ?',
          whereArgs: [policy.scope, today],
        );
        used.addAll(suppressed.map((r) => r['line_id']));
        final lines = [...plan.lines]
          ..sort(
            (a, b) => a.side == 'sell' && b.side == 'buy'
                ? -1
                : a.side == 'buy' && b.side == 'sell'
                ? 1
                : 0,
          );
        final skipBuy =
            policy.scope.startsWith('kis:') &&
            lines.any((l) => l.side == 'buy') &&
            lines.any((l) => l.side == 'sell');
        if (skipBuy) {
          await store.recordKisPolicyBuySkip(
            policyId: controller.policyId!,
            sessionId: controller.sessionId!,
            active: active,
          );
        }
        var sent = 0;
        for (final line in lines) {
          if (used.contains(line.id) || (skipBuy && line.side == 'buy')) {
            continue;
          }
          if (!active()) throw const BusinessError('자동 주문 세션이 중지되었습니다.');
          if (!canSubmitLocMoc(
            nowEt: ref.read(orderClockProvider)(),
            tradingDate: now,
            method: line.method,
            broker: scope!.broker,
            exchange: 'AMEX',
          )) {
            throw const BusinessError(
              '주문 마감 또는 거래일 조건을 벗어났습니다. 누락 주문을 재전송하지 않습니다.',
            );
          }
          final notional = line.price * line.qty;
          if (line.side == 'buy' &&
              (notional > allocation.maxSingleOrderNotional ||
                  plan.checkpoint.state.lots.fold<double>(
                            0,
                            (s, l) => s + l.costBasis,
                          ) +
                          notional >
                      allocation.maxNotional)) {
            throw const BusinessError('큰루프의 단일 주문/총 배정 한도를 초과합니다.');
          }
          await (gateway as ManualOrderSubmission).submitApprovedOrder(
            PolicyOrderApproval(
              policyId: controller.policyId!,
              sessionId: controller.sessionId!,
              active: active,
              checkPolicy: () => policies.checkActive(
                policy.scope,
                controller.policyId!,
                controller.sessionId!,
              ),
              symbol: 'SOXL',
              exchange: 'AMEX',
              side: line.side,
              qty: '${line.qty}',
              price: '${line.price}',
              method: line.method,
              approvedAt: ref.read(orderClockProvider)(),
              operatingCheckpointId: plan.checkpoint.id,
              operatingLineId: line.id,
            ),
          );
          sent++;
        }
        if (ref.exists(trackedOrdersProvider)) {
          ref.invalidate(trackedOrdersProvider);
        }
        return sent == 0
            ? '오늘 계획의 접수·미제출 기록 확인 · 재전송하지 않음'
            : '승인 범위에서 $sent건 접수 · 체결/일말 확인 대기';
      }, audit: ref.watch(operationAuditStoreProvider));
      return controller;
    });

class DongpaAutomationController extends DongpaCloseController {
  DongpaAutomationController(this.policies, super.run, {super.audit})
    : super(
        stopOnError: true,
        auditStage: OperationStage.orderSession,
        failureMessage:
            '자동 주문 처리가 중단되었습니다. 브로커 접수·체결과 저장 기록을 확인하세요. 자동 재전송하지 않습니다.',
      );
  final OrderExecutionPolicyStore policies;
  OrderExecutionPolicy? policy;
  String? policyId, sessionId;
  bool _approving = false, _closed = false;
  int _generation = 0;
  Future<void> approveAndStart(OrderExecutionPolicy value) async {
    if (_closed || _approving || state.running || state.busy) {
      throw const BusinessError('이미 자동 주문 세션을 준비/실행 중입니다.');
    }
    _approving = true;
    final generation = ++_generation;
    try {
      final session = newExecutionSessionId();
      final id = await policies.approve(value, session);
      if (_closed || generation != _generation) {
        await policies.revoke(value.scope, sessionId: session);
        throw const BusinessError('승인 중 앱/계좌/세션이 변경되었습니다.');
      }
      policy = value;
      policyId = id;
      sessionId = session;
      await start();
    } finally {
      _approving = false;
    }
  }

  @override
  void stop({
    bool notify = true,
    OperationEvent reason = OperationEvent.stopped,
  }) {
    ++_generation;
    super.stop(notify: notify, reason: reason);
    final value = policy;
    if (value != null && sessionId != null) {
      unawaited(
        policies.revoke(value.scope, sessionId: sessionId!).catchError((
          Object e,
        ) {
          appLogger.w('자동 주문 권한 저장소 해제 실패 (${e.runtimeType}). 현재 메모리 세션은 중지됨.');
        }),
      );
    }
  }

  @override
  void dispose() {
    _closed = true;
    ++_generation;
    final value = policy;
    final session = sessionId;
    if (value != null && session != null) {
      unawaited(
        policies.revoke(value.scope, sessionId: session).catchError((Object e) {
          appLogger.w('자동 주문 권한 저장소 해제 실패 (${e.runtimeType}). 현재 메모리 세션은 중지됨.');
        }),
      );
    }
    super.dispose();
  }
}
