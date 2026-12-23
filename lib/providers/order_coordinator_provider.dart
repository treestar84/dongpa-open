/// 작은루프 주문을 조정하는 OrderCoordinator 연결.
///
/// 동파·돌파·bond_sgov 세 작은루프가 오늘 낼 주문 라인을 [coordinateOrderLines]
/// 에 모아 병합·충돌 해소·예수금 경합 조정 결과를 계산한다. **순수 조회다** —
/// 어떤 저장소도 쓰지 않고, 계산 자체는 report-only([bigloopAdvisoryProvider]와
/// 동일 원칙)다. 실제 승인/제출 시점에 각 UI가 이 결과를 "참고"만 한다.
///
/// 세 loop provider 중 하나가 throw해도 그 loop만 빈 목록으로 처리해 나머지
/// 계산을 막지 않는다. 계좌 스냅샷이 없거나 손상이면 availableCashUsd로 null을
/// 전달해 [coordinateOrderLines]가 예수금 경합 판정을 보류하게 한다(REQ-021).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/logger.dart';
import '../core/error.dart';
import '../domain/bigloop/order_coordinator.dart';
import '../domain/bondief/bond_ief_types.dart';
import '../domain/bondsgov/bond_sgov_types.dart';
import '../domain/breakout/breakout_types.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/gold_gld/gold_gld_types.dart';
import 'bondief_provider.dart';
import 'bondsgov_provider.dart';
import 'breakout_provider.dart';
import 'dongpa_provider.dart';
import 'dongpa_tqqq_provider.dart';
import 'gold_gld_provider.dart';
import 'kis_provider.dart' show accountSnapshotProvider;

const String dongpaSoxlStrategyId = 'dongpa_soxl';
const String dongpaTqqqStrategyId = 'dongpa_tqqq';
const String breakoutSoxlStrategyId = 'breakout_soxl';
const String bondSgovStrategyId = 'bond_sgov';
const String bondIefStrategyId = 'bond_ief';
const String goldGldStrategyId = 'gold_gld';

const String _soxlSymbol = 'SOXL';
const String _tqqqSymbol = 'TQQQ';

CoordinatorSide _dongpaSide(String orderType) =>
    orderType.startsWith('BUY') ? CoordinatorSide.buy : CoordinatorSide.sell;

String _dongpaMethod(String orderType) =>
    orderType.endsWith('MOC') ? 'MOC' : 'LOC';

/// [DongpaOrderLine] → [CoordinatorLine] 어댑터. 심볼은 SOXL 하드코딩(동파
/// 루프는 SOXL 전용, `today_tab.dart`의 승인 경로와 동일 관례).
List<CoordinatorLine> dongpaLinesToCoordinator(List<DongpaOrderLine> lines) => [
  for (final line in lines)
    CoordinatorLine(
      strategyId: dongpaSoxlStrategyId,
      symbol: _soxlSymbol,
      side: _dongpaSide(line.orderType),
      price: line.price,
      qty: line.qty,
      method: _dongpaMethod(line.orderType),
      sourceRef: line.sourceDate,
    ),
];

/// [DongpaOrderLine] → [CoordinatorLine] 어댑터(dongpa_tqqq, M4 위험 슬리브
/// 다변화). 동파 엔진 자체는 종목 무관 재사용이라 `DongpaOrderLine` 타입은
/// 동일하고, 심볼·strategyId만 TQQQ로 다르다.
List<CoordinatorLine> dongpaTqqqLinesToCoordinator(
  List<DongpaOrderLine> lines,
) => [
  for (final line in lines)
    CoordinatorLine(
      strategyId: dongpaTqqqStrategyId,
      symbol: _tqqqSymbol,
      side: _dongpaSide(line.orderType),
      price: line.price,
      qty: line.qty,
      method: _dongpaMethod(line.orderType),
      sourceRef: line.sourceDate,
    ),
];

CoordinatorSide _koreanSide(String orderType) =>
    orderType.contains('매수') ? CoordinatorSide.buy : CoordinatorSide.sell;

/// [BreakoutOrderLine] → [CoordinatorLine] 어댑터. 돌파는 항상 MOC, 심볼은
/// SOXL 하드코딩(`breakout_operation_view.dart`의 제출 경로와 동일 관례).
List<CoordinatorLine> breakoutLinesToCoordinator(
  List<BreakoutOrderLine> lines,
) => [
  for (final line in lines)
    CoordinatorLine(
      strategyId: breakoutSoxlStrategyId,
      symbol: _soxlSymbol,
      side: _koreanSide(line.orderType),
      price: line.price,
      qty: line.qty,
      method: 'MOC',
      sourceRef: line.sourceDate,
    ),
];

/// [BondSgovOrderLine] → [CoordinatorLine] 어댑터. 항상 LOC, 심볼은 하드코딩
/// 하지 않고 [symbol](config.symbol)을 그대로 쓴다.
List<CoordinatorLine> bondSgovLinesToCoordinator(
  List<BondSgovOrderLine> lines, {
  required String symbol,
}) => [
  for (final line in lines)
    CoordinatorLine(
      strategyId: bondSgovStrategyId,
      symbol: symbol,
      side: _koreanSide(line.orderType),
      price: line.price,
      qty: line.qty,
      method: 'LOC',
      sourceRef: line.sourceDate,
    ),
];

/// [BondIefOrderLine] → [CoordinatorLine] 어댑터. bond_sgov와 동일 관례.
List<CoordinatorLine> bondIefLinesToCoordinator(
  List<BondIefOrderLine> lines, {
  required String symbol,
}) => [
  for (final line in lines)
    CoordinatorLine(
      strategyId: bondIefStrategyId,
      symbol: symbol,
      side: _koreanSide(line.orderType),
      price: line.price,
      qty: line.qty,
      method: 'LOC',
      sourceRef: line.sourceDate,
    ),
];

/// [GoldGldOrderLine] → [CoordinatorLine] 어댑터. bond_sgov와 동일 관례.
List<CoordinatorLine> goldGldLinesToCoordinator(
  List<GoldGldOrderLine> lines, {
  required String symbol,
}) => [
  for (final line in lines)
    CoordinatorLine(
      strategyId: goldGldStrategyId,
      symbol: symbol,
      side: _koreanSide(line.orderType),
      price: line.price,
      qty: line.qty,
      method: 'LOC',
      sourceRef: line.sourceDate,
    ),
];

/// 오늘 세 루프의 주문 라인을 모아 조정한 [CoordinationResult]. 큰루프
/// on/off와 무관하게 항상 계산 가능하다(REQ-072 정신 — 여러 전략이 동시에
/// operating이면 큰루프 없이도 자전거래 문제가 생길 수 있다).
final bigloopCoordinationProvider =
    FutureProvider.autoDispose<CoordinationResult?>((ref) async {
      var lines = <CoordinatorLine>[];

      try {
        final dongpaState = await ref.watch(dongpaStateProvider.future);
        lines = [...lines, ...dongpaLinesToCoordinator(dongpaState.orderLines)];
      } catch (e) {
        // 이 loop만 빈 목록 처리 — 다른 loop 계산을 막지 않는다. 단, 실패
        // 사실은 반드시 로그로 남겨 자전거래 억제 판정 불완전을 추적 가능하게 한다.
        appLogger.w('coordinator: dongpa 라인 조회 실패', error: e);
      }

      try {
        final dongpaTqqqState = await ref.watch(dongpaTqqqStateProvider.future);
        lines = [
          ...lines,
          ...dongpaTqqqLinesToCoordinator(dongpaTqqqState.orderLines),
        ];
      } catch (e) {
        appLogger.w('coordinator: dongpa_tqqq 라인 조회 실패', error: e);
      }

      try {
        final breakoutState = await ref.watch(breakoutStateProvider.future);
        lines = [
          ...lines,
          ...breakoutLinesToCoordinator(breakoutState.orderLines),
        ];
      } catch (e) {
        // 이 loop만 빈 목록 처리.
        appLogger.w('coordinator: breakout 라인 조회 실패', error: e);
      }

      try {
        final bondSgovState = await ref.watch(bondSgovStateProvider.future);
        final bondSgovConfig = await ref.watch(bondSgovConfigProvider.future);
        lines = [
          ...lines,
          ...bondSgovLinesToCoordinator(
            bondSgovState.orderLines,
            symbol: bondSgovConfig.symbol,
          ),
        ];
      } catch (e) {
        // 이 loop만 빈 목록 처리.
        appLogger.w('coordinator: bond_sgov 라인 조회 실패', error: e);
      }

      try {
        final bondIefState = await ref.watch(bondIefStateProvider.future);
        final bondIefConfig = await ref.watch(bondIefConfigProvider.future);
        lines = [
          ...lines,
          ...bondIefLinesToCoordinator(
            bondIefState.orderLines,
            symbol: bondIefConfig.symbol,
          ),
        ];
      } catch (e) {
        // 이 loop만 빈 목록 처리.
        appLogger.w('coordinator: bond_ief 라인 조회 실패', error: e);
      }

      try {
        final goldGldState = await ref.watch(goldGldStateProvider.future);
        final goldGldConfig = await ref.watch(goldGldConfigProvider.future);
        lines = [
          ...lines,
          ...goldGldLinesToCoordinator(
            goldGldState.orderLines,
            symbol: goldGldConfig.symbol,
          ),
        ];
      } catch (e) {
        // 이 loop만 빈 목록 처리.
        appLogger.w('coordinator: gold_gld 라인 조회 실패', error: e);
      }

      double? availableCashUsd;
      CashDeferralReason? cashDeferralReason;
      try {
        final snapshot = await ref.watch(accountSnapshotProvider.future);
        if (snapshot == null) {
          cashDeferralReason = CashDeferralReason.accountUnavailable;
        } else if (snapshot.errors.isNotEmpty) {
          // 잔고 외 미체결/체결 실패도 기존대로 보류한다. 손상이나 환율 문제로
          // 단정하지 않고 실제 실패 항목은 계좌 탭에서 확인하게 한다.
          cashDeferralReason = CashDeferralReason.snapshotIncomplete;
        } else if (!snapshot.balance.cashUsdVerified) {
          cashDeferralReason = CashDeferralReason.usdCashUnverified;
        } else {
          availableCashUsd = snapshot.balance.cashUsd;
        }
      } catch (error) {
        cashDeferralReason = switch (error) {
          KisAuthError() ||
          KiwoomAuthError() => CashDeferralReason.authentication,
          NetworkError() => CashDeferralReason.network,
          ParseError() => CashDeferralReason.invalidCash,
          _ => CashDeferralReason.inquiryFailed,
        };
        appLogger.w('coordinator: 예수금 조회 보류 (${error.runtimeType})');
      }

      return coordinateOrderLines(
        lines: lines,
        availableCashUsd: availableCashUsd,
        cashDeferralReason: cashDeferralReason,
      );
    });

/// 특정 loop 라인 하나([strategyId] + [sourceRef])가 [coordination]에서
/// 어떻게 판정됐는지 조회한 결과. 승인 게이팅에서만 쓰는 "추가 안전망"이다 —
/// [coordination]이 null이면(계산 불가) 항상 [blocked]=false로 fail-open한다.
class CoordinationGate {
  const CoordinationGate({
    required this.blocked,
    this.blockReason,
    this.adjustedQty,
  });

  /// true면 이 라인의 승인/제출을 막아야 한다(억제 대상, 또는 예수금 부족으로
  /// 조정 수량이 0 이하).
  final bool blocked;

  final String? blockReason;

  /// null이면 원래 수량 그대로 제출. 0보다 큰 값이면 이 수량으로 축소해
  /// 제출해야 한다(예수금 경합 조정, REQ-074).
  final int? adjustedQty;

  static const CoordinationGate allow = CoordinationGate(blocked: false);
}

/// [strategyId]/[sourceRef]로 [coordination]의 suppressedLines·cashAdjustments를
/// 조회해 게이팅 판정을 내린다. 정확한 매칭 키를 못 찾으면(이미 승인된 뒤
/// 재계산으로 사라진 경우 등) fail-open — 억제 대상으로 명확히 식별된 경우만
/// 확실히 막는다.
CoordinationGate evaluateCoordinationGate({
  required CoordinationResult? coordination,
  required String strategyId,
  required String sourceRef,
}) {
  if (coordination == null) return CoordinationGate.allow;

  for (final suppressed in coordination.suppressedLines) {
    if (suppressed.line.strategyIds.contains(strategyId) &&
        suppressed.line.sourceRefs.contains(sourceRef)) {
      return CoordinationGate(blocked: true, blockReason: suppressed.reason);
    }
  }

  for (final adjustment in coordination.cashAdjustments) {
    if (adjustment.strategyId == strategyId &&
        adjustment.sourceRef == sourceRef) {
      if (adjustment.adjustedQty <= 0) {
        return const CoordinationGate(
          blocked: true,
          blockReason:
              '예수금 부족 — 코디네이터 판정으로 이 주문은 이번 회차에 제출되지 않습니다. '
              '다음 운영일에 재계산됩니다.',
        );
      }
      return CoordinationGate(
        blocked: false,
        adjustedQty: adjustment.adjustedQty,
      );
    }
  }

  return CoordinationGate.allow;
}

/// [evaluateCoordinationGate]를 [bigloopCoordinationProvider]의 **현재 캐시된
/// 값**과 묶은 편의 함수. 승인 흐름을 새 비동기 대기로 볼모 잡지 않기 위해
/// 일부러 `.future`를 await하지 않는다 — 다른 화면(오늘 탭 어드바이저리 카드
/// 등)이 이미 이 provider를 watch하고 있어 실사용에서는 승인 시점에 값이
/// 준비돼 있는 게 보통이지만, 아직 계산 중이거나(loading) 실패했으면(error)
/// 그 자체가 fail-open 신호다 — [evaluateCoordinationGate]가 coordination이
/// null일 때 항상 허용하는 것과 동일한 원칙.
CoordinationGate readCoordinationGate(
  WidgetRef ref, {
  required String strategyId,
  required String sourceRef,
}) {
  final coordination = ref.read(bigloopCoordinationProvider).valueOrNull;
  return evaluateCoordinationGate(
    coordination: coordination,
    strategyId: strategyId,
    sourceRef: sourceRef,
  );
}
