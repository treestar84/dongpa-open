import 'dart:async';
import '../data/operations/operation_audit_store.dart';
import '../data/dongpa/dongpa_operating_store.dart';
import 'dongpa_operating_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/policy/account_policy_documents.dart';
import 'package:sqflite/sqflite.dart';

import '../data/broker/guarded_broker_repository.dart';
import '../data/broker/halt_gate_broker_repository.dart';
import '../data/orders/halt_switch.dart';
import '../data/orders/order_cancellation.dart';
import '../data/orders/cancellation_journal.dart';
import '../data/orders/broker_observation_store.dart';
import '../data/orders/lifecycle_tracked_broker_repository.dart';
import '../data/orders/order_reconciliation_service.dart';
import '../data/orders/tracked_order_store.dart';
import '../data/orders/sqlite_tracked_order_store.dart';
import '../data/orders/order_account_identity.dart';
import '../data/persistence/db/app_database.dart';
import '../domain/orders/order_account_scope.dart';
import '../domain/orders/manual_order_approval.dart';
import '../core/error.dart';
import '../core/time.dart';
import '../core/date_format.dart';
import '../domain/orders/order_lifecycle.dart';
import '../domain/orders/order_reconciliation.dart';
import '../data/paper/paper_broker_repository.dart';
import '../data/protections/protection_context_builder.dart';
import '../data/repositories/broker_selection_store.dart';
import '../data/strategy/strategy_settings_store.dart';
import '../domain/broker/broker_types.dart';
import '../domain/dongpa_v2/dongpa_v2_config.dart';
import '../domain/protections/protection_config.dart';
import 'dongpa_provider.dart';
import 'kis_provider.dart';
import 'kiwoom_provider.dart';
import 'paper_provider.dart';
import 'protection_provider.dart';
import 'regime_provider.dart';

// ── 브로커 선택 영속화 ──────────────────────────────────────────────────────────

final brokerSelectionStoreProvider = Provider<BrokerSelectionStore>(
  (_) => BrokerSelectionStore(),
);

final orderAccountIdentityProvider = Provider<OrderAccountIdentity>(
  (ref) => OrderAccountIdentity(ref.watch(secureStorageProvider)),
);

final orderClockProvider = Provider<DateTime Function()>((_) => nowEt);

/// Immutable account identity; account numbers never enter the local DB.
final orderAccountScopeProvider = FutureProvider<OrderAccountScope?>((
  ref,
) async {
  final identity = ref.watch(orderAccountIdentityProvider);
  final selected = await ref.watch(confirmedBrokerProvider.future);
  switch (selected) {
    case BrokerId.kis:
      final config = await ref.watch(kisConfigProvider.future);
      if (config == null || !config.isConfigured) return null;
      final normalized = config.normalized;
      return identity.resolve(
        broker: selected,
        accountNo: normalized.accountNo,
        productCode: normalized.accountProductCode,
        environment: normalized.isMock ? 'mock' : 'live',
      );
    case BrokerId.kiwoom:
      final config = await ref.watch(kiwoomConfigProvider.future);
      if (config == null || !config.isConfigured) return null;
      final normalized = config.normalized;
      return identity.resolve(
        broker: selected,
        accountNo: normalized.accountNo,
        environment: normalized.isMock ? 'mock' : 'live',
      );
  }
});

/// Active journal is account/environment-scoped; old broker-only JSON needs review.
final orderDatabaseOpenerProvider = Provider<Future<Database> Function()>(
  (_) =>
      () => AppDatabase.instance,
);

final operationAuditStoreProvider = Provider<OperationAuditStore>((ref) {
  final scope = ref.watch(orderAccountScopeProvider.future);
  return OperationAuditStore(
    database: ref.watch(orderDatabaseOpenerProvider),
    scope: () => scope,
  );
});

final operationAuditEventsProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(operationAuditStoreProvider).recent(),
);

final accountPolicyDocumentsProvider = Provider<AccountPolicyDocuments>((ref) {
  final scope = ref.watch(orderAccountScopeProvider.future);
  return AccountPolicyDocuments(
    scope: () => scope,
    database: ref.watch(orderDatabaseOpenerProvider),
  );
});

final trackedOrderStoreProvider = Provider<TrackedOrderStore>((ref) {
  final scope = ref.watch(orderAccountScopeProvider.future);
  return SqliteTrackedOrderStore(
    scope: () => scope,
    enforceLiveCapitalSafety: true,
    database: ref.watch(orderDatabaseOpenerProvider),
  );
});

final cancellationJournalProvider = Provider<CancellationJournal>((ref) {
  final scope = ref.watch(orderAccountScopeProvider.future);
  return CancellationJournal(scope, ref.watch(orderDatabaseOpenerProvider));
});

final cancelAttemptProvider = FutureProvider.autoDispose
    .family<Map<String, Object?>?, CancelOrderKey>(
      (ref, key) => ref.watch(cancellationJournalProvider).find(key),
    );

final recentCancellationsProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(cancellationJournalProvider).recent(),
);

final sessionCancelAttemptProvider = Provider.autoDispose
    .family<SessionCancelAttempt?, (BrokerAccountRepository, CancelOrderKey)>((
      ref,
      target,
    ) {
      final (origin, key) = target;
      return ref.watch(orderCancellationProvider).sessionAttempt(origin, key);
    });

final Provider<OrderCancellationService> orderCancellationProvider =
    Provider<OrderCancellationService>((ref) {
      var active = true;
      ref.onDispose(() => active = false);
      return OrderCancellationService(
        ref.watch(trackedOrderStoreProvider),
        ref.watch(orderClockProvider),
        journal: ref.watch(cancellationJournalProvider),
        onSessionChange: () {
          if (active) ref.invalidate(sessionCancelAttemptProvider);
        },
        onChange: () {
          if (!active) return;
          ref.invalidate(cancelAttemptProvider);
          ref.invalidate(recentCancellationsProvider);
        },
      );
    });

final brokerObservationStoreProvider = Provider<BrokerObservationStore>((ref) {
  final scope = ref.watch(orderAccountScopeProvider.future);
  return BrokerObservationStore(
    scope: () => scope,
    database: ref.watch(orderDatabaseOpenerProvider),
  );
});

final dongpaOperatingStoreProvider = Provider<DongpaOperatingStore>((ref) {
  final scope = ref.watch(orderAccountScopeProvider.future);
  return DongpaOperatingStore(
    scope: () => scope,
    database: ref.watch(orderDatabaseOpenerProvider),
    clock: ref.watch(orderClockProvider),
  );
});

final brokerObservationProvider =
    FutureProvider.autoDispose<BrokerObservation?>(
      (ref) => ref.watch(brokerObservationStoreProvider).latest(),
    );

/// [strategyId]가 낸, 아직 종결되지 않은(제출됨/부분체결) 주문번호 집합.
/// 같은 심볼을 여러 전략이 매매할 때(동파·돌파 SOXL) UI가 "이 미체결이 내
/// 전략 주문인지" 식별하는 데 쓴다(2026-07-27, `PendingOrderCancelSection`).
/// 실경로에서만 기록되므로(mock/paper는 [LifecycleTrackedBrokerRepository]를
/// 거치지 않음) 그 경우 빈 집합을 반환하고, 소비처는 이를 "식별 불가"로
/// 취급해 별도 경고와 함께 폴백해야 한다 — 빈 집합을 "미체결 없음"으로
/// 오인하면 안 된다.
final strategyTrackedOrderNosProvider = FutureProvider.autoDispose
    .family<Set<String>, String>((ref, strategyId) async {
      final store = ref.watch(trackedOrderStoreProvider);
      final clock = ref.watch(orderClockProvider);
      final orders = await store.load();
      if (orders.isEmpty) return const {};
      final today = dateCompact(clock());
      const openPhases = {OrderPhase.submitted, OrderPhase.partiallyFilled};
      return {
        for (final o in orders)
          if (o.strategyId == strategyId &&
              o.tradingDate == today &&
              openPhases.contains(o.phase) &&
              o.orderNo != null)
            o.orderNo!,
      };
    });

/// 실주문은 처리됐지만 로컬 감사기록 저장에 실패한 최근 상태. 주문 결과는
/// 바꾸지 않고 감사 화면에 경고를 남겨 사용자가 브로커 내역을 직접 확인하게 한다.
final orderAuditFailureProvider = StateProvider<OrderAuditFailure?>((ref) {
  ref.watch(orderAccountScopeProvider);
  return null;
});

/// 파일 센티널 HALT 킬스위치. 제출 시점마다 파일 존재를 직접 확인하므로
/// 인스턴스는 상태가 없다.
final haltSwitchProvider = Provider<HaltSwitch>((_) => const HaltSwitch());

/// HALT 트립 여부(설정 화면 표시용). 토글 후에는 invalidate로 재판독한다 —
/// 주문 차단 자체는 이 provider가 아니라 제출 경로의 파일 확인이 담당하므로,
/// 이 값이 낡아도 안전성에는 영향이 없다.
final haltTrippedProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(haltSwitchProvider).isTripped(),
);

/// HALT 발동 사유(파일 내용, 진단용). 트립 아니면 null.
final haltReasonProvider = FutureProvider.autoDispose<String?>(
  (ref) => ref.watch(haltSwitchProvider).reason(),
);

/// 재시작 대사 서비스(브로커별 스코프). 스로틀 상태(_lastRunAt)를 유지해야
/// 하므로 autoDispose하지 않는다.
final orderReconciliationServiceProvider = Provider<OrderReconciliationService>(
  (ref) {
    final scope = ref.watch(orderAccountScopeProvider.future);
    return OrderReconciliationService(
      trackedStore: ref.watch(trackedOrderStoreProvider),
      observations: ref.watch(brokerObservationStoreProvider),
      reviewedDongpaReady: ref
          .watch(dongpaOperatingStoreProvider)
          .readyForReviewedBuy,
      clock: ref.watch(orderClockProvider),
      ackStore: ReconcileAckStore(
        accountScope: () async {
          final account = await scope;
          if (account == null) throw const StorageError('대사 계좌를 확인할 수 없습니다.');
          return account.key.replaceAll(':', '_');
        },
      ),
      halt: ref.watch(haltSwitchProvider),
    );
  },
);

/// 마지막 대사 결과(감사 화면 표면화용). null이면 아직 대사가 실행되지 않았거나
/// 대사 대상이 없었다는 뜻이다.
final lastReconcileReportProvider = StateProvider<ReconcileReport?>((ref) {
  ref.watch(orderAccountScopeProvider);
  return null;
});

final foregroundReconciliationCountProvider = StateProvider<int>((ref) {
  ref.watch(orderReconciliationServiceProvider);
  return 0;
});

/// 현재 선택된 브로커. 기본값 KIS(한국투자증권). 앱 시작 시 저장된 값으로
/// 비동기 복원되며, 이후 [select]를 통해 변경 시 즉시 영속화된다.
class SelectedBrokerNotifier extends StateNotifier<BrokerId> {
  SelectedBrokerNotifier(this._ref) : super(BrokerId.kis) {
    _restore();
  }

  final Ref _ref;
  final _ready = Completer<void>();
  Future<void> _writes = Future.value();
  bool _savedChoice = false;
  bool _restoreFailed = false;

  // Selecting the same broker also recovers a failed initial read.
  @override
  bool updateShouldNotify(BrokerId old, BrokerId current) => true;

  Future<BrokerId> get confirmed async {
    await _ready.future;
    if (_restoreFailed) throw const StorageError('현재 증권사를 다시 선택하세요.');
    return state;
  }

  Future<void> _restore() async {
    try {
      final saved = await _ref.read(brokerSelectionStoreProvider).load();
      if (!_savedChoice && saved != null && mounted) state = saved;
    } catch (_) {
      _restoreFailed = !_savedChoice;
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> select(BrokerId brokerId) {
    final store = _ref.read(brokerSelectionStoreProvider);
    final write = _writes.then((_) async {
      await store.save(brokerId);
      final notify = mounted && (state != brokerId || _restoreFailed);
      _savedChoice = true;
      _restoreFailed = false;
      if (notify) {
        state = brokerId;
      }
      if (!_ready.isCompleted) _ready.complete();
    });
    _writes = write.then<void>((_) {}, onError: (_, _) {});
    return write;
  }
}

final selectedBrokerProvider =
    StateNotifierProvider<SelectedBrokerNotifier, BrokerId>(
      (ref) => SelectedBrokerNotifier(ref),
    );

final confirmedBrokerProvider = FutureProvider<BrokerId>((ref) async {
  final notifier = ref.watch(selectedBrokerProvider.notifier);
  try {
    return await notifier.confirmed;
  } finally {
    // Subscribe after restoration so an explicit choice cannot strand the
    // initial future while no widget is listening to this provider yet.
    ref.watch(selectedBrokerProvider);
  }
});

// ── 활성 브로커 리포지토리 ───────────────────────────────────────────────────────

/// 선택된 브로커에 대응하는 계좌 리포지토리. 설정이 없으면 null.
final activeBrokerRepositoryProvider =
    FutureProvider.autoDispose<BrokerAccountRepository?>((ref) async {
      final selected = await ref.watch(confirmedBrokerProvider.future);
      switch (selected) {
        case BrokerId.kis:
          return ref.watch(kisRepositoryProvider.future);
        case BrokerId.kiwoom:
          return ref.watch(kiwoomRepositoryProvider.future);
      }
    });

/// 주문 **제출 전용** 리포지토리. 조회(잔고·시세·미체결)는 여전히
/// [activeBrokerRepositoryProvider]를 쓰고, 이 provider는 submitOrder 경로만
/// 감싼다. **전략 ID로 family 키잉**한다 — paper 라우팅·실경로 TIF 게이트
/// 판정이 **해당 전략의 run mode**를 읽으므로, 동파 paper + 돌파 operating
/// 조합에서 돌파 주문이 잘못 paper로 새는 일이 없다.
///
/// 두 신규 기능은 모두 기본 off라 기본 상태(전 전략 preview_only)에서는
/// [inner]를 그대로 반환한다(기존 동작 100% 동일 보장):
/// 단, 동파 V2는 이 라우팅 로직 전에서 항상 null로 차단한다.
///
/// - 해당 전략 모드가 `paper_enabled`면 [PaperBrokerRepository]로 라우팅해
///   가상 체결 큐에 적재한다(시세류는 실제 repo에 위임). 그 외 모드는 불변.
/// - Protections 가드가 하나라도 활성이면 [GuardedBrokerRepository]로 감싸
///   신규 매수 앞단에서 서킷브레이커를 평가한다. 컨텍스트는 이 시점에 해소한
///   스냅샷(동파 state·제출 이력)으로 lazy 조립한다 — 순환 의존 회피. 가드는
///   전략 무관 전역 서킷브레이커라 전략과 상관없이 동일하게 적용된다.
///
/// **페이퍼 지갑(체결 큐·현금)은 전략별로 분리하지 않고 broker-scoped 단일
/// [paperSessionStoreProvider]를 공유한다.** 지갑 분리는 파일 스코프·정산
/// 트리거([paperSettleOnEntryProvider])까지 전략별로 쪼개는 큰 수술이라
/// 이번 범위 밖이다. 라우팅만 전략별로 분리해, 동파 paper와 돌파 operating이
/// 섞여도 돌파 실주문이 paper로 오라우팅되지 않게 한다. 지갑 공유로 인한
/// 전략 간 체결 혼선은 현재 paper가 동파 검증 용도로만 쓰이므로 실질 무해.
final orderSubmissionRepositoryProvider = FutureProvider.autoDispose
    .family<BrokerAccountRepository?, String>((ref, strategyId) async {
      // V2 remains structurally disconnected from every broker submission
      // implementation. Do this before resolving the active repository so a
      // future generic caller cannot bypass the UI's preview-only controls.
      if (strategyId == dongpaV2StrategyId) return null;
      // A manual confirmation can outlive a frame with no provider listeners.
      // Keep this strategy gateway for the app session; dependency changes
      // (account/environment/settings) still dispose it and revoke old handles.
      ref.keepAlive();
      final inner = await ref.watch(activeBrokerRepositoryProvider.future);
      if (inner == null) return null;
      final bool innerIsMock;
      try {
        innerIsMock = inner.isMock;
      } catch (_) {
        throw const BusinessError('브로커 계좌 환경을 확인할 수 없습니다. 연결 설정을 다시 확인하세요.');
      }
      var current = true;
      ref.onDispose(() => current = false);

      // 안전 게이트 입력(실행 모드·Protections 설정)은 **로드 완료까지 await**
      // 한다(fail-closed). 과거엔 valueOrNull로 동기 판독했으나, 콜드 스타트
      // (설정 로드 전 첫 프레임)에서 '기능 off'로 오간주되어 paper 라우팅과
      // 서킷브레이커가 조용히 우회 → 실주문이 새어나갈 수 있었다. 설정이
      // 준비되기 전에는 repo를 반환하지 않고 로딩 상태로 남긴다(소비처는 모두
      // .future를 await한다). 여기서 await하는 provider들은 어느 것도
      // orderSubmissionRepositoryProvider를 되참조하지 않아 순환이 없다.
      final runStates = await ref.watch(strategyRunStatesProvider.future);
      final runMode = strategyRunModeOf(runStates, strategyId);

      BrokerAccountRepository repo = inner;

      // 1) Paper 라우팅 (기본 off — 기본 모드 preview_only).
      if (runMode == 'paper_enabled') {
        final store = await ref.watch(paperSessionStoreProvider.future);
        repo = PaperBrokerRepository(
          brokerId: inner.brokerId,
          innerRepo: inner,
          sessionStore: store,
        );
      }

      // 2) Protections 래핑 (기본 off — 전 가드 비활성). 설정은 반드시 await하되,
      //    가드가 하나라도 켜진 경우에만 컨텍스트 입력(state/config/history)을
      //    로드해 조립한다 — 기본 off 경로는 동파 state를 아예 건드리지 않는다.
      final settings = await ref.watch(protectionSettingsProvider.future);
      if (settings.hasAnyEnabled &&
          (innerIsMock || runMode == 'paper_enabled')) {
        final state = await ref.watch(dongpaStateProvider.future);
        final history = await ref.watch(mockSubmitHistoryProvider.future);
        repo = GuardedBrokerRepository(
          inner: repo,
          chainBuilder: () => buildChain(settings),
          contextBuilder: () => buildProtectionContext(
            state: state,
            submitHistory: history,
            asOf: DateTime.now(),
          ),
        );
      }

      // 3) 실경로(모의·페이퍼 아님) TIF 게이트 + 생명주기 추적. 모의/페이퍼는
      //    검증·시뮬 용도라 시간 제약을 면제하고 감싸지 않는다 — 기본 off
      //    불변식(모의 계좌 + 전 가드 비활성 = inner identity)도 보존된다.
      //    환경 판정 실패도 실전 게이트를 거친다. 미확인을 모의로 간주하지 않는다.
      final isRealSubmission = !innerIsMock && runMode != 'paper_enabled';
      if (isRealSubmission) {
        // Policy edits revoke previously opened order confirmations. Read again
        // at submission so a pending async provider refresh cannot bypass limits.
        await ref.watch(strategyAllocationsProvider.future);
        final allocationStore = ref.watch(strategySettingsStoreProvider);
        final baseCapital = (await ref.watch(
          dongpaConfigProvider.future,
        )).initialCapital;
        if (strategyId == 'dongpa_soxl') {
          // A changed strategy configuration revokes any open confirmation.
          await ref.watch(dongpaEffectiveConfigProvider.future);
        }
        final auditFailureState = ref.read(orderAuditFailureProvider.notifier);
        final reconciliation = ref.watch(orderReconciliationServiceProvider);
        repo = LifecycleTrackedBrokerRepository(
          inner: repo,
          requireManualApproval: true,
          store: ref.watch(trackedOrderStoreProvider),
          strategyId: strategyId,
          clock: ref.watch(orderClockProvider),
          checkOrderPolicy: (order) async {
            // Liquidation and cancellation remain available under their
            // existing gates when a strategy is disabled or its budget shrinks.
            if (order.side != OrderSide.buy) return;
            final allocations = await allocationStore.loadAllocations(
              totalCapital: baseCapital,
            );
            if (!current) {
              throw const BusinessError('계좌 또는 배분이 변경되었습니다. 주문을 다시 확인하세요.');
            }
            final matches = allocations
                .where((a) => a.strategyId == strategyId)
                .toList();
            if (matches.length != 1 || !matches.single.enabled) {
              throw const BusinessError('활성화된 배분이 있는 전략만 신규 매수할 수 있습니다.');
            }
            final allocation = matches.single;
            final singleLimit = allocation.maxSingleOrderNotional;
            final totalLimit = allocation.maxNotional;
            if (!singleLimit.isFinite ||
                singleLimit <= 0 ||
                !totalLimit.isFinite ||
                totalLimit <= 0 ||
                order.price <= 0) {
              throw const BusinessError('유효한 매수 금액 상한을 확인할 수 없습니다.');
            }
            final cents = orderCashCents(order.price.toString(), order.qty);
            if (cents > availableCashCents(singleLimit) ||
                cents > availableCashCents(totalLimit)) {
              throw const BusinessError(
                '신규 매수가 전략의 1회 주문 한도를 초과합니다. 배분과 주문을 확인하세요.',
              );
            }
          },
          onAuditFailure: (failure) => auditFailureState.state = failure,
          beforeOrder: strategyId != 'dongpa_soxl'
              ? null
              : () async {
                  final operating = ref.read(dongpaOperatingStoreProvider);
                  if (await operating.latest() == null) return;
                  final report = await reconciliation.run(inner, force: true);
                  if (!current || report == null || report.queryFailed) {
                    throw const BusinessError('계좌 대사를 다시 완료하세요.');
                  }
                  // Regenerate from current market/config inputs for EVERY submission.
                  await prepareDongpaOperatingPlan(ref, operating);
                  if (!current) {
                    throw const BusinessError('계좌 또는 주문 설정이 변경되었습니다.');
                  }
                },
          beforeBuy: () async {
            try {
              await reconciliation.ensureReadyForBuy(
                inner,
                strategyId: strategyId,
              );
            } finally {
              if (current) {
                ref.read(lastReconcileReportProvider.notifier).state =
                    reconciliation.lastReport;
                ref.invalidate(brokerObservationProvider);
              }
            }
            if (!current) throw const BusinessError('계좌 또는 주문 설정이 변경되었습니다.');
          },
          beforeCancel: () async {
            if (!current) {
              throw const BusinessError(
                '계좌 또는 주문 설정이 변경되었습니다. 취소 화면을 새로고침하세요.',
              );
            }
          },
          beforeSubmit: () async {
            if (runMode != 'operating') {
              throw const BusinessError('실전 운용으로 활성화한 전략만 실주문을 승인할 수 있습니다.');
            }
            if (!current) {
              throw const BusinessError(
                '계좌 또는 주문 설정이 변경되었습니다. 주문 화면을 새로고침하세요.',
              );
            }
            if (await ref.read(haltSwitchProvider).isTripped()) {
              throw const BusinessError('HALT 상태에서는 새 주문을 보낼 수 없습니다.');
            }
            if (!current) throw const BusinessError('계좌 또는 주문 설정이 변경되었습니다.');
          },
        );
        // 4) HALT 파일 센티널 — 실경로 최외곽. 제출 시점마다 파일 존재를
        //    직접 확인하므로, 앱 상태·설정 로드와 무관하게 파일 하나로 전량
        //    차단할 수 있는 최종 안전장치다.
        repo = HaltGateBrokerRepository(
          inner: repo,
          halt: ref.watch(haltSwitchProvider),
        );
      }

      return repo;
    });

// ── 활성 브로커 설정 상태 (UI 브로커-중립 뷰모델) ─────────────────────────────────

class BrokerConfigStatus {
  const BrokerConfigStatus({
    required this.brokerId,
    required this.isConfigured,
    this.environment,
    this.accountMask,
  });

  final BrokerId brokerId;
  final bool isConfigured;
  final String? environment; // 'mock' | 'real'
  final String? accountMask;

  bool get isMock => environment == 'mock';
}

final activeBrokerConfigStatusProvider =
    FutureProvider.autoDispose<BrokerConfigStatus>((ref) async {
      final selected = await ref.watch(confirmedBrokerProvider.future);
      switch (selected) {
        case BrokerId.kis:
          final config = await ref.watch(kisConfigProvider.future);
          if (config == null || !config.isConfigured) {
            return BrokerConfigStatus(brokerId: selected, isConfigured: false);
          }
          final normalized = config.normalized;
          return BrokerConfigStatus(
            brokerId: selected,
            isConfigured: true,
            environment: normalized.environment,
            accountMask: normalized.accountMask,
          );
        case BrokerId.kiwoom:
          final config = await ref.watch(kiwoomConfigProvider.future);
          if (config == null || !config.isConfigured) {
            return BrokerConfigStatus(brokerId: selected, isConfigured: false);
          }
          final normalized = config.normalized;
          return BrokerConfigStatus(
            brokerId: selected,
            isConfigured: true,
            environment: normalized.environment,
            accountMask: normalized.accountMask,
          );
      }
    });
