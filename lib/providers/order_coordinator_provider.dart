/// 오늘의 전략별 주문을 모아 충돌과 현금 부족을 계산한다. 저장하거나
/// 전송하지 않는다. 계산하지 못한 전략은 미리보기에 표시하고, 실전 매수는
/// 원래 후보가 이 목록에 있는지 확인한 뒤 별도의 전송 검사를 거친다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/logger.dart';
import '../core/error.dart';
import '../domain/account/account_evidence.dart';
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
import 'kis_provider.dart'
    show accountSnapshotProvider, accountEvidenceFreshProvider;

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

final bigloopCoordinationProvider =
    FutureProvider.autoDispose<CoordinationResult?>((ref) async {
      final lines = <CoordinatorLine>[];
      final unavailable = <String>{};
      void failed(String id, Object error) {
        unavailable.add(id);
        appLogger.w('coordinator: $id 주문 조회 실패 (${error.runtimeType})');
      }

      try {
        final dongpaState = await ref.watch(dongpaStateProvider.future);
        lines.addAll(dongpaLinesToCoordinator(dongpaState.orderLines));
      } catch (e) {
        failed(dongpaSoxlStrategyId, e);
      }

      try {
        final dongpaTqqqState = await ref.watch(dongpaTqqqStateProvider.future);
        lines.addAll(dongpaTqqqLinesToCoordinator(dongpaTqqqState.orderLines));
      } catch (e) {
        failed(dongpaTqqqStrategyId, e);
      }

      try {
        final breakoutState = await ref.watch(breakoutStateProvider.future);
        lines.addAll(breakoutLinesToCoordinator(breakoutState.orderLines));
      } catch (e) {
        failed(breakoutSoxlStrategyId, e);
      }

      try {
        final bondSgovState = await ref.watch(bondSgovStateProvider.future);
        final bondSgovConfig = await ref.watch(bondSgovConfigProvider.future);
        lines.addAll(
          bondSgovLinesToCoordinator(
            bondSgovState.orderLines,
            symbol: bondSgovConfig.symbol,
          ),
        );
      } catch (e) {
        failed(bondSgovStrategyId, e);
      }

      try {
        final bondIefState = await ref.watch(bondIefStateProvider.future);
        final bondIefConfig = await ref.watch(bondIefConfigProvider.future);
        lines.addAll(
          bondIefLinesToCoordinator(
            bondIefState.orderLines,
            symbol: bondIefConfig.symbol,
          ),
        );
      } catch (e) {
        failed(bondIefStrategyId, e);
      }

      try {
        final goldGldState = await ref.watch(goldGldStateProvider.future);
        final goldGldConfig = await ref.watch(goldGldConfigProvider.future);
        lines.addAll(
          goldGldLinesToCoordinator(
            goldGldState.orderLines,
            symbol: goldGldConfig.symbol,
          ),
        );
      } catch (e) {
        failed(goldGldStrategyId, e);
      }

      double? availableCashUsd;
      CashDeferralReason? cashDeferralReason;
      try {
        final snapshot = await ref.watch(accountSnapshotProvider.future);
        if (snapshot == null) {
          cashDeferralReason = CashDeferralReason.accountUnavailable;
        } else if (!isCompleteAccountSnapshot(snapshot)) {
          // 잔고 외 미체결/체결 실패도 기존대로 보류한다. 손상이나 환율 문제로
          // 단정하지 않고 실제 실패 항목은 계좌 탭에서 확인하게 한다.
          cashDeferralReason = CashDeferralReason.snapshotIncomplete;
        } else if (!ref.watch(
          accountEvidenceFreshProvider(snapshot.fetchedAt),
        )) {
          cashDeferralReason = CashDeferralReason.snapshotExpired;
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
        unavailableStrategies: unavailable,
      );
    });

/// An unrelated strategy's successful response cannot authorize this buy.
String? liveBuyCoordinationIssue(
  CoordinationResult? result,
  DongpaOrderLine candidate,
) {
  if (!candidate.orderType.startsWith('BUY')) return null;
  if (result == null || result.cashJudgmentDeferred) {
    return '매수 보류 · 전략별 수량과 USD 예수금 확인 필요';
  }
  final input = result.inputs
      .where(
        (line) =>
            line.strategyId == dongpaSoxlStrategyId &&
            line.side == CoordinatorSide.buy &&
            line.sourceRef == candidate.sourceDate,
      )
      .singleOrNull;
  if (result.unavailableStrategies.contains(dongpaSoxlStrategyId) ||
      input == null ||
      input.symbol != _soxlSymbol ||
      input.price != candidate.price ||
      input.qty != candidate.qty ||
      input.method != _dongpaMethod(candidate.orderType)) {
    return '매수 보류 · 동파법 SOXL 조정 전 주문이 다르거나 없습니다. 시세·계좌를 새로고침하세요.';
  }
  return null;
}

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

/// Suppression and funding adjustments only target buys. A sell may share
/// the buy's strategy and source date. Never apply a stale quantity to a
/// different line or choose arbitrarily between two matching adjustments.
CoordinationGate evaluateCoordinationGate({
  required CoordinationResult? coordination,
  required String strategyId,
  required String sourceRef,
  required bool isBuy,
  required int requestedQty,
}) {
  if (!isBuy || coordination == null) return CoordinationGate.allow;
  for (final suppressed in coordination.suppressedLines) {
    if (suppressed.line.side == CoordinatorSide.buy &&
        suppressed.line.includes(strategyId, sourceRef)) {
      return CoordinationGate(blocked: true, blockReason: suppressed.reason);
    }
  }

  final matches = coordination.cashAdjustments.where(
    (a) => a.strategyId == strategyId && a.sourceRef == sourceRef,
  );
  if (matches.isEmpty) return CoordinationGate.allow;
  if (matches.length != 1 ||
      matches.single.originalQty != requestedQty ||
      matches.single.adjustedQty > requestedQty) {
    return const CoordinationGate(
      blocked: true,
      blockReason: '주문 수량과 조정 내역이 일치하지 않습니다. 계획을 새로고침하세요.',
    );
  }
  if (matches.single.adjustedQty <= 0) {
    return const CoordinationGate(
      blocked: true,
      blockReason: '예수금 부족으로 조정 수량이 0주입니다. 계좌 잔액을 확인하세요.',
    );
  }
  return CoordinationGate(
    blocked: false,
    adjustedQty: matches.single.adjustedQty,
  );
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
  required bool isBuy,
  required int requestedQty,
}) {
  final coordination = ref.read(bigloopCoordinationProvider).asData?.value;
  return evaluateCoordinationGate(
    coordination: coordination,
    strategyId: strategyId,
    sourceRef: sourceRef,
    isBuy: isBuy,
    requestedQty: requestedQty,
  );
}
