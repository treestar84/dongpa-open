import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/kis/mock_submit_history_store.dart';
import '../data/protections/protection_context_builder.dart';
import '../data/protections/protection_settings_store.dart';
import '../domain/broker/broker_types.dart';
import '../domain/protections/protection_config.dart';
import '../domain/protections/protection_models.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';
import 'regime_provider.dart';

/// Protections 설정 저장소(broker-scoped). 선택 브로커가 바뀌면 새 스코프
/// 인스턴스를 만든다 — 다른 영속 저장소와 동일 패턴.
final protectionSettingsStoreProvider = Provider<ProtectionSettingsStore>((
  ref,
) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return ProtectionSettingsStore(
    brokerScope: brokerScope,
    documents: ref.watch(accountPolicyDocumentsProvider),
  );
});

/// 현재 Protections 설정. 저장값이 없으면 [ProtectionSettings.defaults]
/// (전 가드 비활성) — 기본 off 원칙.
final protectionSettingsProvider = FutureProvider<ProtectionSettings>((
  ref,
) async {
  return ref.watch(protectionSettingsStoreProvider).load();
});

/// 제출 이력(가드 컨텍스트 조립용). 주입 가능한 접합점으로 분리해 테스트에서
/// 디스크(path_provider) 없이 오버라이드할 수 있게 한다.
final mockSubmitHistoryProvider =
    FutureProvider<List<KisMockSubmitHistoryEntry>>((ref) async {
      final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
      return KisMockSubmitHistoryStore(brokerScope: brokerScope).load();
    });

/// 동파 엔진 산출물 + 제출 이력 → [ProtectionContext]. 신규 주문 노출은
/// 한 분할 시드액(초기자본/분할수)을 대표값으로 사용한다.
final protectionContextProvider = FutureProvider.autoDispose<ProtectionContext>(
  (ref) async {
    final state = await ref.watch(dongpaStateProvider.future);
    final config = await ref.watch(dongpaEffectiveConfigProvider.future);
    final history = await ref.watch(mockSubmitHistoryProvider.future);
    final perSplitNotional = config.seedSplit > 0
        ? config.initialCapital / config.seedSplit
        : 0.0;
    return buildProtectionContext(
      state: state,
      submitHistory: history,
      asOf: DateTime.now(),
      proposedOrderNotional: perSplitNotional,
    );
  },
);

/// 현재 발동 중인 첫 잠금(없으면 null). 주문 섹션의 사유 배지·상태 표시용.
/// 활성 가드가 없으면 컨텍스트를 만들 필요 없이 즉시 null을 반환한다.
///
/// autoDispose: 유일 소비처가 위젯(ops_advanced_section)이라, keepAlive로 두면
/// autoDispose인 [protectionContextProvider]→[dongpaStateProvider]를 영구 핀한다.
/// 위젯이 떠날 때 함께 해소되도록 autoDispose로 둔다.
final activeProtectionLockProvider =
    FutureProvider.autoDispose<ProtectionVerdict?>((ref) async {
      final settings = await ref.watch(protectionSettingsProvider.future);
      if (!settings.hasAnyEnabled) return null;
      final repo = await ref.watch(activeBrokerRepositoryProvider.future);
      if (repo != null && !repo.isMock) {
        if (settings.stoplossGuardEnabled ||
            settings.maxDrawdownGuardEnabled ||
            settings.cooldownPeriodEnabled) {
          return ProtectionVerdict.lock(
            'actual_evidence_required',
            reason: '실제 정산 이력 연결 전 신규 매수 보류. 가상 성과는 실전 보호 근거로 사용하지 않습니다.',
          );
        }
        // Actual exposure is evaluated atomically with the submitted order.
        return null;
      }
      final chain = buildChain(settings);
      final ctx = await ref.watch(protectionContextProvider.future);
      return chain.firstLock(ctx);
    });
