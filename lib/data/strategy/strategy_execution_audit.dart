import '../../domain/account/account_models.dart';
import 'strategy_settings_store.dart';

class StrategyExecutionContext {
  const StrategyExecutionContext({
    required this.strategyId,
    required this.symbol,
    required this.strategyQty,
    required this.contextLabel,
    required this.protectionNote,
    this.referenceOrderPrice,
    this.referenceMode,
    this.referenceSeason,
    this.referenceWeek,
  });

  final String strategyId;
  final String symbol;
  final int strategyQty;
  final String contextLabel;
  final String protectionNote;
  final double? referenceOrderPrice;
  final String? referenceMode;
  final int? referenceSeason;
  final int? referenceWeek;
}

class StrategyExecutionAuditProjection {
  const StrategyExecutionAuditProjection({
    required this.title,
    required this.basis,
    required this.symbol,
    required this.recentFilledQty,
    required this.accountQty,
    required this.strategyQty,
    required this.statusLabel,
    required this.contextLabel,
    required this.protectionNote,
    required this.rows,
  });

  final String title;
  final String basis;
  final String symbol;
  final int recentFilledQty;
  final int accountQty;
  final int strategyQty;
  final String statusLabel;
  final String contextLabel;
  final String protectionNote;
  final List<StrategyExecutionAuditRow> rows;
}

class StrategyExecutionAuditRow {
  const StrategyExecutionAuditRow({
    required this.title,
    required this.orderPriceText,
    required this.contextText,
    required this.executionNote,
    required this.filledPrice,
    required this.orderTime,
  });

  final String title;
  final String orderPriceText;
  final String contextText;
  final String executionNote;
  final double filledPrice;
  final String orderTime;
}

StrategyExecutionAuditProjection buildStrategyExecutionAuditProjection({
  required List<FilledOrder> filledOrders,
  required List<Position> positions,
  required List<StrategyRunState> runStates,
  required StrategyExecutionContext context,
}) {
  final activeState = _selectRunState(runStates);
  final strategyId = activeState?.strategyId ?? context.strategyId;
  final label = strategyLabel(strategyId);
  final usesContextStrategy = strategyId == context.strategyId;
  final symbol = context.symbol;
  final matchingFills = filledOrders
      .where((order) => order.symbol.toUpperCase() == symbol.toUpperCase())
      .toList(growable: false);
  final buyQty = matchingFills
      .where((order) => order.side == 'buy')
      .fold(0, (sum, order) => sum + _intValue(order.filledQty));
  final accountQty = positions
      .where(
        (position) => position.symbol.toUpperCase() == symbol.toUpperCase(),
      )
      .fold(0, (sum, position) => sum + _intValue(position.qty));
  final statusLabel = _statusLabel(
    accountQty: accountQty,
    strategyQty: context.strategyQty,
  );

  return StrategyExecutionAuditProjection(
    title: '$label 기준 실행 해석',
    basis: '최근 체결 기준',
    symbol: symbol,
    recentFilledQty: buyQty,
    accountQty: accountQty,
    strategyQty: context.strategyQty,
    statusLabel: statusLabel,
    contextLabel: usesContextStrategy ? context.contextLabel : '현재 전략 컨텍스트',
    protectionNote: usesContextStrategy
        ? context.protectionNote
        : '동파법 전용 원장에 덮어쓰지 않습니다',
    rows: matchingFills
        .map(
          (order) => StrategyExecutionAuditRow(
            title:
                '${_sideLabel(order.side)} · ${order.symbol} · ${_intValue(order.filledQty)}주',
            orderPriceText:
                !usesContextStrategy || context.referenceOrderPrice == null
                ? '전략 기준 주문가 -'
                : '${_strategyShortLabel(context.strategyId)} 기준 주문가 ${_money(context.referenceOrderPrice)}',
            contextText: usesContextStrategy
                ? _contextText(context)
                : '현재 전략 컨텍스트',
            executionNote: '실제 체결가를 우선으로 해석',
            filledPrice: order.filledPrice,
            orderTime: order.orderTime,
          ),
        )
        .toList(growable: false),
  );
}

StrategyRunState? _selectRunState(List<StrategyRunState> states) {
  for (final state in states) {
    if (state.mode == 'operating') return state;
  }
  for (final state in states) {
    if (state.strategyId == 'dongpa_soxl') return state;
  }
  return states.isEmpty ? null : states.first;
}

String _statusLabel({required int accountQty, required int strategyQty}) {
  if (strategyQty <= 0) {
    return accountQty > 0 ? '전략 외 보유 확인' : '전략 수량 일치';
  }
  if (accountQty < strategyQty) return '부분 실행 상태';
  if (accountQty > strategyQty) return '초과 보유 상태';
  return '전략 수량 일치';
}

String _contextText(StrategyExecutionContext context) {
  final parts = [
    if (context.referenceMode != null) context.referenceMode!,
    if (context.referenceSeason != null) '시즌 ${context.referenceSeason}',
    if (context.referenceWeek != null) '${context.referenceWeek}주차',
  ];
  return parts.isEmpty ? context.contextLabel : parts.join(' · ');
}

String _sideLabel(String side) => side == 'buy' ? '매수' : '매도';

String _strategyShortLabel(String strategyId) => switch (strategyId) {
  'dongpa_soxl' => '동파',
  _ => strategyLabel(strategyId),
};

String _money(double? value) =>
    value == null ? '-' : '\$${value.toStringAsFixed(2)}';

int _intValue(String value) => double.tryParse(value)?.round() ?? 0;
