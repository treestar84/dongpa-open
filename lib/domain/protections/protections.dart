import 'protection_models.dart';

/// 룩백 [lookbackDays] 내 손절(wasStopLoss) 청산이 [tradeLimit]회 이상이면
/// 잠금. 잠금은 **트리거 사건(룩백 내 마지막 손절 청산일)** 시점부터
/// [stopDurationDays]일간 유효하며, `ctx.asOf`가 그 만료 시점을 지나면 다시
/// 통과한다(지속시간 집행). 만료를 집행하지 않으면 발동 조건이 계속 참인 한
/// 잠금이 영구처럼 동작하므로, evaluate 내부에서 만료를 판정한다.
///
/// 연속 손절 청산 횟수 기반 서킷브레이커.
class StoplossGuard implements Protection {
  const StoplossGuard({
    this.lookbackDays = 20,
    this.tradeLimit = 3,
    this.stopDurationDays = 5,
  });

  @override
  String get id => 'stoploss_guard';

  final int lookbackDays;
  final int tradeLimit;
  final int stopDurationDays;

  @override
  ProtectionVerdict evaluate(ProtectionContext ctx) {
    final cutoff = ctx.asOf.subtract(Duration(days: lookbackDays));
    final stopLosses = ctx.recentClosedTrades
        .where(
          (t) =>
              t.wasStopLoss &&
              !t.date.isBefore(cutoff) &&
              !t.date.isAfter(ctx.asOf),
        )
        .toList();
    if (stopLosses.length >= tradeLimit) {
      // 트리거 사건 = 룩백 내 마지막(최신) 손절 청산일. 지속시간은 그 시점부터.
      final lastStopLossDate = stopLosses
          .map((t) => t.date)
          .reduce((a, b) => b.isAfter(a) ? b : a);
      final lockedUntil = lastStopLossDate.add(
        Duration(days: stopDurationDays),
      );
      if (!ctx.asOf.isBefore(lockedUntil)) {
        return ProtectionVerdict.allow(id);
      }
      return ProtectionVerdict.lock(
        id,
        lockedUntil: lockedUntil,
        reason:
            '최근 $lookbackDays일 내 손절 ${stopLosses.length}회 (기준 $tradeLimit회)',
      );
    }
    return ProtectionVerdict.allow(id);
  }
}

/// equity 곡선의 룩백 [lookbackDays] 구간에서 peak-to-trough 드로다운율이
/// [maxDrawdownRate]를 초과하면 잠금. 잠금은 **트리거 사건(최악 드로다운의
/// 트로프 발생일)** 시점부터 [stopDurationDays]일간 유효하며, `ctx.asOf`가 그
/// 만료 시점을 지나면 다시 통과한다(지속시간 집행).
///
/// 기간 내 최대 낙폭(MDD) 기반 서킷브레이커.
class MaxDrawdownGuard implements Protection {
  const MaxDrawdownGuard({
    this.lookbackDays = 60,
    this.maxDrawdownRate = 0.20,
    this.stopDurationDays = 10,
  });

  @override
  String get id => 'max_drawdown_guard';

  final int lookbackDays;
  final double maxDrawdownRate;
  final int stopDurationDays;

  @override
  ProtectionVerdict evaluate(ProtectionContext ctx) {
    final cutoff = ctx.asOf.subtract(Duration(days: lookbackDays));
    final points =
        ctx.equityCurve
            .where((p) => !p.date.isBefore(cutoff) && !p.date.isAfter(ctx.asOf))
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));
    if (points.isEmpty) return ProtectionVerdict.allow(id);

    double peak = points.first.totalAssets;
    double worstDrawdown = 0;
    DateTime troughDate = points.first.date;
    for (final p in points) {
      if (p.totalAssets > peak) peak = p.totalAssets;
      if (peak <= 0) continue;
      final drawdown = (peak - p.totalAssets) / peak;
      if (drawdown > worstDrawdown) {
        worstDrawdown = drawdown;
        troughDate = p.date;
      }
    }

    if (worstDrawdown > maxDrawdownRate) {
      // 트리거 사건 = 최악 드로다운의 트로프 발생일. 지속시간은 그 시점부터.
      final lockedUntil = troughDate.add(Duration(days: stopDurationDays));
      if (!ctx.asOf.isBefore(lockedUntil)) {
        final currentDrawdown = peak > 0
            ? 1 - points.last.totalAssets / peak
            : 1.0;
        if (currentDrawdown > maxDrawdownRate) {
          return ProtectionVerdict.lock(
            id,
            reason: '대기 기간이 지났지만 낙폭이 한도를 초과합니다. 회복 확인이 필요합니다.',
          );
        }
        return ProtectionVerdict.allow(id);
      }
      return ProtectionVerdict.lock(
        id,
        lockedUntil: lockedUntil,
        reason:
            '최근 $lookbackDays일 드로다운 ${(worstDrawdown * 100).toStringAsFixed(1)}%'
            ' (기준 ${(maxDrawdownRate * 100).toStringAsFixed(1)}%)',
      );
    }
    return ProtectionVerdict.allow(id);
  }
}

/// 가장 최근 손절 청산 이후 [cooldownDays]일이 지나지 않았으면 잠금. 트리거
/// 사건(마지막 손절 청산일) 기준으로 만료를 이미 집행한다 — H4 지속시간 원칙과
/// 동일(`ctx.asOf`가 lockedUntil을 지나면 통과).
///
/// 손절 청산 직후 냉각(Cooldown) 대기 가드.
class CooldownPeriod implements Protection {
  const CooldownPeriod({this.cooldownDays = 2});

  @override
  String get id => 'cooldown_period';

  final int cooldownDays;

  @override
  ProtectionVerdict evaluate(ProtectionContext ctx) {
    final stopLossTrades = ctx.recentClosedTrades.where((t) => t.wasStopLoss);
    if (stopLossTrades.isEmpty) return ProtectionVerdict.allow(id);

    final lastStopLoss = stopLossTrades.reduce(
      (a, b) => b.date.isAfter(a.date) ? b : a,
    );
    final lockedUntil = lastStopLoss.date.add(Duration(days: cooldownDays));
    if (ctx.asOf.isBefore(lockedUntil)) {
      return ProtectionVerdict.lock(
        id,
        lockedUntil: lockedUntil,
        reason: '최근 손절(${lastStopLoss.date}) 후 쿨다운 $cooldownDays일 미경과',
      );
    }
    return ProtectionVerdict.allow(id);
  }
}

/// (현재 노출 + 예상 신규 주문 노출) / 총자산이 [maxExposureRate]를 초과하면
/// 즉시 잠금(시간 기반 해제 없음). [allowOverride]가 true면 이 잠금은
/// overridable로 표시되고, 사용자가 [overrideActive]를 켜면 한도 초과를
/// 허용(사유를 남긴 채 통과)한다.
///
/// 포트폴리오 총자산 대비 최대 노출 비율 게이트.
class ExposureGate implements Protection {
  const ExposureGate({
    this.maxExposureRate = 0.8,
    this.allowOverride = true,
    this.overrideActive = false,
  });

  @override
  String get id => 'exposure_gate';

  final double maxExposureRate;

  /// 이 게이트가 오버라이드 대상이 될 수 있는지(설정 UI에 토글을 노출할지).
  /// false면 오버라이드 불가한 단단한 잠금이다.
  final bool allowOverride;

  /// 사용자가 명시적으로 켠 오버라이드 활성 상태(설정 토글, 기본 false).
  /// [allowOverride]가 true이고 이 값도 true일 때만 한도 초과가 허용된다.
  final bool overrideActive;

  @override
  ProtectionVerdict evaluate(ProtectionContext ctx) {
    // fail-closed: 노출률을 계산할 수 없는 입력(총자산 0 이하·비유한값)은
    // 허용이 아니라 잠금이다. 이 가드가 켜져 있다는 건 사용자가 노출 상한을
    // 원한다는 뜻인데, 판정 불가를 통과로 바꾸면 손상값이 상한을 조용히
    // 우회한다(불변조건: API 필수 숫자 fail-closed). 오버라이드 불가 —
    // 손상 입력 통과는 사용자 의사로도 허용하지 않는다.
    if (!ctx.totalAssets.isFinite ||
        ctx.totalAssets <= 0 ||
        !ctx.currentExposure.isFinite ||
        !ctx.proposedOrderNotional.isFinite) {
      return ProtectionVerdict.lock(
        id,
        reason: '노출률 판정 입력이 손상되어 계산 불가(총자산 ${ctx.totalAssets}) — fail-closed',
        overridable: false,
      );
    }
    final projectedExposure =
        (ctx.currentExposure + ctx.proposedOrderNotional) / ctx.totalAssets;
    if (projectedExposure > maxExposureRate) {
      final reason =
          '예상 노출률 ${(projectedExposure * 100).toStringAsFixed(1)}%'
          ' (기준 ${(maxExposureRate * 100).toStringAsFixed(1)}%)';
      if (allowOverride && overrideActive) {
        // 오버라이드 활성 → 사유를 남긴 채 통과.
        return ProtectionVerdict.allow(id, reason: '$reason — 오버라이드 허용');
      }
      return ProtectionVerdict.lock(
        id,
        reason: reason,
        overridable: allowOverride,
      );
    }
    return ProtectionVerdict.allow(id);
  }
}

/// 주문 제출 이력에서 동일 에러가 [sameErrorLimit]회 연속되거나, 성공 없이
/// [noProgressLimit]회 연속 실패하면 잠금(시간 기반 해제 없음). 성공 시도가
/// 끼면 두 카운터 모두 리셋된다.
///
/// 연속 주문 제출 실패/정체 감시 서킷브레이커.
///
/// **운용 상태(준비 중)**: 현재 제출 이력 소스(KisMockSubmitHistoryStore)는
/// 성공한 request-shaping만 적재하고 실패/에러를 기록하지 않는다. 따라서
/// 실전 컨텍스트에서는 항상 succeeded=true만 들어와 이 가드가 발동하지
/// 못한다. 설정 UI에서는 '준비 중'으로 비활성 노출하며, 제출 경로가 실패
/// 이력을 기록하기 시작하면 buildChain·UI에서 재활성화한다. 로직·테스트는
/// 그대로 유지한다(재활성화 즉시 동작 보장).
class StagnationBreaker implements Protection {
  const StagnationBreaker({this.sameErrorLimit = 3, this.noProgressLimit = 5});

  @override
  String get id => 'stagnation_breaker';

  final int sameErrorLimit;
  final int noProgressLimit;

  @override
  ProtectionVerdict evaluate(ProtectionContext ctx) {
    final sortedDesc = List<SubmitAttempt>.of(ctx.recentSubmitAttempts)
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    var consecutiveFailures = 0;
    for (final attempt in sortedDesc) {
      if (attempt.succeeded) break;
      consecutiveFailures++;
    }

    var consecutiveSameError = 0;
    String? currentKey;
    for (final attempt in sortedDesc) {
      if (attempt.succeeded || attempt.errorKey == null) break;
      if (currentKey == null) {
        currentKey = attempt.errorKey;
        consecutiveSameError = 1;
      } else if (attempt.errorKey == currentKey) {
        consecutiveSameError++;
      } else {
        break;
      }
    }

    if (consecutiveSameError >= sameErrorLimit) {
      return ProtectionVerdict.lock(
        id,
        reason: '동일 오류($currentKey) $consecutiveSameError회 연속',
      );
    }
    if (consecutiveFailures >= noProgressLimit) {
      return ProtectionVerdict.lock(
        id,
        reason: '무진전(연속 실패) $consecutiveFailures회',
      );
    }
    return ProtectionVerdict.allow(id);
  }
}

/// 등록된 Protection들을 순서대로 평가하는 체인.
class ProtectionChain {
  const ProtectionChain(this.protections);

  final List<Protection> protections;

  /// 등록된 모든 Protection의 판정을 등록 순서대로 반환.
  List<ProtectionVerdict> evaluateAll(ProtectionContext ctx) =>
      protections.map((p) => p.evaluate(ctx)).toList();

  /// 등록 순서상 가장 먼저 발동한 잠금 판정. 없으면 null(통과).
  ProtectionVerdict? firstLock(ProtectionContext ctx) {
    for (final protection in protections) {
      final verdict = protection.evaluate(ctx);
      if (verdict.isLock) return verdict;
    }
    return null;
  }
}
