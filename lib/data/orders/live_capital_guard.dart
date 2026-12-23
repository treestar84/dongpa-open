import 'dart:convert';
import 'dart:math' as math;
import 'package:sqflite/sqflite.dart';
import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/orders/order_lifecycle.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/strategy/strategy_allocation.dart';
import '../../domain/protections/protection_config.dart';
import '../bigloop/bigloop_store.dart';
import '../dongpa/dongpa_operating_store.dart';
import '../policy/account_policy_documents.dart';
import 'broker_observation_store.dart';

/// Mandatory account-level ceiling. Additional protection settings can only
/// reduce this allowance. This is an order budget, not a loss guarantee.
const liveMaximumExposureRate = 0.80;
const liveCostReserveRate = 0.005;

/// Conservative exposure: never credit proceeds of an unfilled sell, never
/// assume an outside SOXL holding belongs to another strategy's risk budget.
void validateCapitalExposure({
  required AccountBalance balance,
  required StrategyAllocation allocation,
  required double confirmedCapital,
  required TrackedOrder order,
  required List<TrackedOrder> openBuys,
  double exposureRate = liveMaximumExposureRate,
}) {
  if (!balance.cashUsdVerified ||
      !balance.cashUsd.isFinite ||
      balance.cashUsd < 0 ||
      !balance.totalEvalUsd.isFinite ||
      balance.totalEvalUsd < 0) {
    throw const BusinessError('실제 USD 자산을 확인할 수 없습니다.');
  }
  double positionTotal = 0, symbolExposure = 0;
  final keys = <String>{};
  for (final p in balance.positions) {
    final qty = int.tryParse(p.qty);
    if (p.currency != 'USD' ||
        qty == null ||
        qty < 0 ||
        !p.evalUsd.isFinite ||
        p.evalUsd < 0 ||
        !p.avgPrice.isFinite ||
        p.avgPrice < 0 ||
        (qty > 0 && (p.evalUsd <= 0 || p.avgPrice <= 0)) ||
        !keys.add('${p.symbol}/${p.exchange}')) {
      throw const BusinessError('보유 수량·평가액·통화가 불완전합니다.');
    }
    positionTotal += p.evalUsd;
    if (p.symbol == order.symbol) {
      symbolExposure += math.max(p.evalUsd, p.avgPrice * qty);
    }
  }
  if ((positionTotal - balance.totalEvalUsd).abs() > 0.02) {
    throw const BusinessError('보유 종목 평가합계가 계좌 평가액과 일치하지 않습니다.');
  }
  final allPending = openBuys.fold<int>(
    0,
    (sum, o) => sum + orderCashCents(o.price.toString(), o.qty),
  );
  final symbolPending = openBuys
      .where((o) => o.symbol == order.symbol)
      .fold<int>(
        0,
        (sum, o) => sum + orderCashCents(o.price.toString(), o.qty),
      );
  final amount = orderCashCents(order.price.toString(), order.qty);
  final reserve = ((allPending + amount) * liveCostReserveRate).ceil();
  final symbolReserve = ((symbolPending + amount) * liveCostReserveRate).ceil();
  final cap = math.min(allocation.maxNotional, confirmedCapital);
  if (!allocation.enabled ||
      !allocation.maxNotional.isFinite ||
      !confirmedCapital.isFinite ||
      !cap.isFinite ||
      cap <= 0 ||
      !allocation.maxSingleOrderNotional.isFinite ||
      allocation.maxSingleOrderNotional <= 0 ||
      amount > availableCashCents(allocation.maxSingleOrderNotional) ||
      availableCashCents(symbolExposure) +
              symbolPending +
              amount +
              symbolReserve >
          availableCashCents(cap)) {
    throw const BusinessError('보유·미체결·비용 여유금을 합한 전략 총한도를 초과합니다.');
  }
  final assets = balance.cashUsd + balance.totalEvalUsd;
  if (!assets.isFinite ||
      assets <= 0 ||
      !exposureRate.isFinite ||
      exposureRate <= 0 ||
      exposureRate > liveMaximumExposureRate ||
      availableCashCents(positionTotal) + allPending + amount + reserve >
          availableCashCents(assets * exposureRate) ||
      allPending + amount + reserve > availableCashCents(balance.cashUsd)) {
    throw const BusinessError('계좌 평가액 기준 투자비중 80%·USD 현금·비용 여유금 한도를 초과합니다.');
  }
}

/// Runs INSIDE the same transaction that commits approval, intent and funding.
/// No settings read or simulation can race between this check and reservation.
Future<void> enforceLiveCapitalGuard(
  DatabaseExecutor tx,
  String scope,
  TrackedOrder order,
  List<TrackedOrder> existing,
  DateTime now,
) async {
  if (order.strategyId != 'dongpa_soxl' ||
      order.symbol != 'SOXL' ||
      order.exchange != 'AMEX') {
    throw const BusinessError('이 전략의 실제 소유·비용 원장 연결이 미검증입니다. 실전 주문을 보류합니다.');
  }
  final modes = await AccountPolicyDocuments.readIn(tx, scope, 'run_states');
  final states = modes?['states'];
  if (states is! List ||
      states
              .where(
                (s) =>
                    s is Map &&
                    s['strategy_id'] == order.strategyId &&
                    s['mode'] == 'operating',
              )
              .length !=
          1) {
    throw const BusinessError('이 계좌에서 실전 운용을 다시 활성화하세요.');
  }
  final checkpoint = await requireCurrentOperatingCheckpoint(tx, scope, now);
  final observations = await tx.query(
    'broker_observations',
    where: 'scope = ?',
    whereArgs: [scope],
    orderBy: 'observed_at DESC, rowid DESC',
    limit: 1,
  );
  if (observations.isEmpty) throw const BusinessError('신선한 계좌 대사가 필요합니다.');
  final observation = BrokerObservation.fromJson(
    jsonDecode(observations.single['payload'] as String)
        as Map<String, dynamic>,
  );
  if (!observation.reservationsChecked) {
    throw const BusinessError('예약 주문 조회가 완료되지 않았습니다. 예약을 포함해 계좌를 다시 대사하세요.');
  }
  final age = now.toUtc().difference(observation.observedAt.toUtc());
  if (age.isNegative || age > const Duration(minutes: 2)) {
    throw const BusinessError('계좌 대사가 만료되었습니다. 다시 조회하세요.');
  }
  // Existing ownership/lot checks in linkOperatingOrder remain required for sells.
  if (order.side != OrderSide.buy) return;
  final policy = await AccountPolicyDocuments.readIn(tx, scope, 'bigloop');
  if (policy == null) throw const BusinessError('이 계좌의 전략 배분을 저장하고 다시 승인하세요.');
  BigLoopStore.validatePolicy(policy);
  final allocations = (policy['allocations'] as List).map(
    (a) => StrategyAllocation.fromJson(Map<String, dynamic>.from(a as Map)),
  );
  final matches = allocations
      .where((a) => a.strategyId == order.strategyId)
      .toList();
  if (matches.length != 1) throw const BusinessError('계좌별 전략 배분이 없습니다.');
  final rawSettings = await AccountPolicyDocuments.readIn(
    tx,
    scope,
    'protections',
  );
  final settings = rawSettings == null
      ? ProtectionSettings.defaults
      : ProtectionSettings.fromStoredJson(rawSettings);
  if (settings.stoplossGuardEnabled ||
      settings.maxDrawdownGuardEnabled ||
      settings.cooldownPeriodEnabled) {
    throw const BusinessError(
      '선택한 손실·쿨다운 보호에 실제 정산 이력 연결이 필요합니다. 가상 성과로 실전 매수를 허용하지 않습니다.',
    );
  }
  validateCapitalExposure(
    balance: observation.balance,
    allocation: matches.single,
    confirmedCapital: checkpoint.state.capital,
    order: order,
    openBuys: existing
        .where(
          (o) =>
              o.side == OrderSide.buy &&
              const {
                OrderPhase.submitted,
                OrderPhase.partiallyFilled,
              }.contains(o.phase),
        )
        .toList(),
    exposureRate: settings.exposureGateEnabled
        ? math.min(
            liveMaximumExposureRate,
            settings.exposureGateMaxExposureRate,
          )
        : liveMaximumExposureRate,
  );
}

/// Immutable approval context checked again immediately before network dispatch.
Future<String> liveCapitalEvidenceDigest(
  DatabaseExecutor tx,
  String scope, {
  DateTime? now,
}) async {
  final policies = await tx.query(
    'account_policy_documents',
    columns: ['name', 'payload'],
    where: 'scope = ? AND name IN (?, ?, ?)',
    whereArgs: [scope, 'bigloop', 'run_states', 'protections'],
    orderBy: 'name',
  );
  final observations = await tx.query(
    'broker_observations',
    columns: ['digest', 'observed_at'],
    where: 'scope = ?',
    whereArgs: [scope],
    orderBy: 'observed_at DESC, rowid DESC',
    limit: 1,
  );
  if (now != null) {
    final seen = observations.isEmpty
        ? null
        : DateTime.tryParse(observations.single['observed_at'] as String);
    final age = seen == null ? null : now.difference(seen);
    if (age == null || age.isNegative || age > const Duration(minutes: 2)) {
      throw const BusinessError('전송 직전 계좌 관측이 만료되었습니다. 다시 대사하세요.');
    }
  }
  return operatingDigest({
    'scope': scope,
    'policies': policies,
    'observation': [
      for (final row in observations) {'digest': row['digest']},
    ],
  });
}
