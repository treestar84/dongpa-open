import 'package:decimal/decimal.dart';

import '../../core/trading_date.dart';
import 'dongpa_config.dart';
import 'dongpa_operating_state.dart';

class SettlementReviewRequired implements Exception {
  const SettlementReviewRequired(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

Decimal settlementMoney(String value, {bool signed = false}) {
  if (!RegExp(r'^-?[0-9]{1,12}(\.[0-9]{1,12})?$').hasMatch(value)) {
    throw const SettlementReviewRequired('USD 금액의 형식·정밀도를 확인하세요.');
  }
  final amount = Decimal.parse(value);
  if ((!signed && amount < Decimal.zero) ||
      amount.abs() > Decimal.fromInt(90000000000)) {
    throw const SettlementReviewRequired('USD 금액 범위를 확인하세요.');
  }
  return amount;
}

enum ExecutionCostSource {
  brokerStatement,
  paperAssumption,
  brokerAggregate,
  policyNoExecution,
  userNoExecution,
}

enum ExecutionStatus {
  filled,
  expired,
  rejected,
  pending,
  unknown,
  skipped,
  notSubmitted,
}

/// A cumulative statement, NOT an increment and NOT a fee-rate estimate.
/// Explicit zero fee fields are required; absent values stay unconfirmed.
class ExecutionCosts {
  const ExecutionCosts({
    required this.orderId,
    required this.date,
    required this.filledQty,
    required this.grossUsd,
    required this.commissionUsd,
    required this.secUsd,
    required this.otherUsd,
    required this.source,
    required this.evidence,
  }) : reportedComponents = null;
  const ExecutionCosts.aggregate({
    required this.orderId,
    required this.date,
    required this.filledQty,
    required this.grossUsd,
    required this.evidence,
    required Map<String, String> components,
  }) : reportedComponents = components,
       source = ExecutionCostSource.brokerAggregate,
       commissionUsd = '',
       secUsd = '',
       otherUsd = '';
  final Map<String, String>? reportedComponents;
  final String orderId,
      date,
      grossUsd,
      commissionUsd,
      secUsd,
      otherUsd,
      evidence;
  final int filledQty;
  final ExecutionCostSource source;
  Decimal get total {
    if (source == ExecutionCostSource.brokerAggregate) {
      if (reportedComponents == null || reportedComponents!.isEmpty) {
        throw const SettlementReviewRequired('API 비용 합계 증거 누락');
      }
      return reportedComponents!.values.fold(
        Decimal.zero,
        (sum, v) => sum + settlementMoney(v),
      );
    }
    return settlementMoney(commissionUsd) +
        settlementMoney(secUsd) +
        settlementMoney(otherUsd);
  }

  Map<String, dynamic> toJson() => {
    'orderId': orderId,
    'date': date,
    'filledQty': filledQty,
    'grossUsd': grossUsd,
    if (source == ExecutionCostSource.brokerAggregate)
      'reportedComponents': reportedComponents
    else ...{
      'commissionUsd': commissionUsd,
      'secUsd': secUsd,
      'otherUsd': otherUsd,
    },
    'source': source.name,
    'evidence': evidence,
  };
  factory ExecutionCosts.fromJson(Map<String, dynamic> j) {
    if (j['source'] == 'brokerAggregate') {
      return ExecutionCosts.aggregate(
        orderId: j['orderId'] as String,
        date: j['date'] as String,
        filledQty: j['filledQty'] as int,
        grossUsd: j['grossUsd'] as String,
        evidence: j['evidence'] as String,
        components: Map<String, String>.from(j['reportedComponents'] as Map),
      );
    }
    return ExecutionCosts(
      orderId: j['orderId'] as String,
      date: j['date'] as String,
      filledQty: j['filledQty'] as int,
      grossUsd: j['grossUsd'] as String,
      commissionUsd: j['commissionUsd'] as String,
      secUsd: j['secUsd'] as String,
      otherUsd: j['otherUsd'] as String,
      source: ExecutionCostSource.values.byName(j['source'] as String),
      evidence: j['evidence'] as String,
    );
  }
}

class ExecutionStatement {
  const ExecutionStatement({
    required this.orderId,
    required this.lineId,
    required this.date,
    required this.side,
    required this.orderedQty,
    required this.filledQty,
    required this.grossUsd,
    required this.status,
    required this.costs,
    this.currency = 'USD',
  });
  final String orderId, lineId, date, side, grossUsd, currency;
  final int orderedQty, filledQty;
  final ExecutionStatus status;
  final ExecutionCosts? costs;
  Map<String, dynamic> toJson() => {
    'orderId': orderId,
    'lineId': lineId,
    'date': date,
    'side': side,
    'orderedQty': orderedQty,
    'filledQty': filledQty,
    'grossUsd': grossUsd,
    'currency': currency,
    'status': status.name,
    'costs': costs?.toJson(),
  };
  factory ExecutionStatement.fromJson(Map<String, dynamic> j) =>
      ExecutionStatement(
        orderId: j['orderId'] as String,
        lineId: j['lineId'] as String,
        date: j['date'] as String,
        side: j['side'] as String,
        orderedQty: j['orderedQty'] as int,
        filledQty: j['filledQty'] as int,
        grossUsd: j['grossUsd'] as String,
        currency: j['currency'] as String,
        status: ExecutionStatus.values.byName(j['status'] as String),
        costs: j['costs'] == null
            ? null
            : ExecutionCosts.fromJson(
                Map<String, dynamic>.from(j['costs'] as Map),
              ),
      );
}

/// Carry explicitly known renewal history across daily commits; an empty
/// history for an existing account is not silently equivalent to zero profits.
class DongpaLedger {
  DongpaLedger({
    required this.state,
    required List<String> realizedHistory,
    required this.withdrawalRenewals,
    required this.hasEverHeld,
  }) : realizedHistory = List.unmodifiable(realizedHistory);
  final DongpaOperatingState state;
  final List<String> realizedHistory;
  final int withdrawalRenewals;
  final bool hasEverHeld;
  factory DongpaLedger.initial(DongpaConfig config, String asOf) =>
      DongpaLedger(
        state: DongpaOperatingState(
          asOf: asOf,
          capital: config.initialCapital,
          cash: config.initialCapital,
          completedDays: 0,
          season: 1,
          outsideQty: 0,
          lots: [],
          note: '오프라인 초기 원금 · 실제 자산 아님',
        ),
        realizedHistory: [],
        withdrawalRenewals: 0,
        hasEverHeld: false,
      );
  Map<String, dynamic> toJson() => {
    'state': state.toJson(),
    'realizedHistory': realizedHistory,
    'withdrawalRenewals': withdrawalRenewals,
    'hasEverHeld': hasEverHeld,
  };
  factory DongpaLedger.fromJson(Map<String, dynamic> j) {
    final ledger = DongpaLedger(
      state: DongpaOperatingState.fromJson(
        Map<String, dynamic>.from(j['state'] as Map),
      ),
      realizedHistory: (j['realizedHistory'] as List).cast<String>(),
      withdrawalRenewals: j['withdrawalRenewals'] as int,
      hasEverHeld: j['hasEverHeld'] as bool,
    );
    if (ledger.realizedHistory.length > ledger.state.completedDays ||
        ledger.withdrawalRenewals < 0 ||
        (!ledger.hasEverHeld && ledger.state.holdingQty > 0)) {
      throw const SettlementReviewRequired('운용 이력이 일관되지 않습니다.');
    }
    for (final value in ledger.realizedHistory) {
      settlementMoney(value, signed: true);
    }
    parseTradingDate(ledger.state.asOf);
    return ledger;
  }
}

class DongpaDaySettlement {
  const DongpaDaySettlement({
    required this.ledger,
    required this.feesUsd,
    required this.realizedUsd,
    required this.cashChangeUsd,
    required this.withdrawalPlannedUsd,
  });
  final DongpaLedger ledger;
  final String feesUsd, realizedUsd, cashChangeUsd, withdrawalPlannedUsd;
  Map<String, dynamic> toJson() => {
    'ledger': ledger.toJson(),
    'feesUsd': feesUsd,
    'realizedUsd': realizedUsd,
    'cashChangeUsd': cashChangeUsd,
    'withdrawalPlannedUsd': withdrawalPlannedUsd,
  };
}
