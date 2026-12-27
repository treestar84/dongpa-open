/// 운용 탭 Zone 1 "오늘의 스냅샷" provider. 기존 provider들을 조합만 하며
/// 신규 원장·계산 로직은 없다. 의도적으로 동기 [Provider]로 둔다 — 일부
/// 하위 provider가 실패해도(예: bond_sgov 가격 조회 실패) 나머지 필드는
/// 계속 표시되도록 `.valueOrNull`로 개별 폴백한다(전략 목록 카드와 동일한
/// fail-open 표시 관례, 하나의 FutureProvider로 묶어 전체를 blank 처리하지 않음).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/bigloop/portfolio_snapshot.dart';
import '../domain/account/account_evidence.dart';
import 'broker_provider.dart';
import 'bigloop_provider.dart';
import 'bondsgov_provider.dart';
import 'breakout_provider.dart';
import 'dongpa_provider.dart';
import 'kis_provider.dart';
import 'order_coordinator_provider.dart';

final portfolioSnapshotProvider = Provider<PortfolioSnapshot>((ref) {
  final account = ref.watch(accountSnapshotProvider).valueOrNull;
  final totalCapital = ref.watch(bigLoopTotalCapitalProvider).valueOrNull;
  // 큰루프가 꺼져 있으면 Zone 2(PortfolioHeaderCard)는 "비활성" 문구만 보여
  // 승인 UI 자체가 없다 — proposeBigloopPlan은 enabled 여부와 무관하게 항상
  // 플랜을 계산하므로, 여기서 걸러주지 않으면 "승인 N" 칩이 탭해도 아무
  // 반응 없는 죽은 링크가 된다(엔지니어링 규칙 위반이 아니라 UX 정합성 문제).
  final bigloopEnabled = ref.watch(bigloopEnabledProvider).valueOrNull ?? false;
  final proposedPlan = bigloopEnabled
      ? ref.watch(bigloopProposedPlanProvider).valueOrNull
      : null;
  final dongpaState = ref.watch(dongpaStateProvider).valueOrNull;
  final breakoutState = ref.watch(breakoutStateProvider).valueOrNull;
  final bondSgovState = ref.watch(bondSgovStateProvider).valueOrNull;
  final coordination = ref.watch(bigloopCoordinationProvider).valueOrNull;

  // lastClose가 없으면(가격 캐시 미조회) evaluationAmount는 0으로 폴백돼
  // 있다(bondsgov_provider.dart) — 그 0을 그대로 빼면 보유 원가 전액을
  // 가짜 손실로 표시하게 되므로, 가격을 못 구한 상태는 손익 자체를 null로
  // 둔다(0으로 위장 금지 원칙).
  final bondSgovUnrealizedPnl =
      bondSgovState == null || bondSgovState.lastClose == null
      ? null
      : bondSgovState.evaluationAmount -
            bondSgovState.avgCost * bondSgovState.holdingQty;

  // 계좌 스냅샷이 부분 조회 실패(errors 비어있지 않음)여도 balance는 항상
  // 반환값을 갖는다(kis_provider.dart가 실패 시 0으로 채운 AccountBalance를
  // 반환) — 그 0을 진짜 손익으로 표시하면 손상값을 감추는 것과 같으므로,
  // errors가 있으면 계좌 손익을 신뢰하지 않고 전략합산 폴백으로 넘긴다.
  final accountPnlTrusted =
      account != null &&
      ref.watch(accountEvidenceFreshProvider(account.fetchedAt)) &&
      verifiedAccountCapital(account, ref.watch(orderClockProvider)()) != null;

  return buildPortfolioSnapshot(
    totalCapital: totalCapital,
    accountUnrealizedPnlUsd: accountPnlTrusted
        ? account.balance.unrealizedPnlUsd
        : null,
    accountUnrealizedPnlPct: accountPnlTrusted
        ? account.balance.unrealizedPnlPct
        : null,
    dongpaEvalPnl: dongpaState?.boardSummary.totalEvalPnl,
    breakoutRealizedPnl: breakoutState?.totalRealizedPnl,
    bondSgovUnrealizedPnl: bondSgovUnrealizedPnl,
    pendingApprovalCount: proposedPlan != null ? 1 : 0,
    plannedOrderCount:
        (dongpaState?.orderLines.length ?? 0) +
        (breakoutState?.orderLines.length ?? 0) +
        (bondSgovState?.orderLines.length ?? 0),
    suppressedCount: coordination?.suppressedLines.length ?? 0,
    dividendReminderCount: (bondSgovState?.pendingDividendReminder ?? false)
        ? 1
        : 0,
  );
});
