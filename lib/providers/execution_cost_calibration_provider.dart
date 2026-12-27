// 실체결-종가 비용 관측의 수집/추천 접합점. 그리디 paper-actual 비교 결과는
// 사용하지 않고, 추적 주문번호가 정확히 일치한 완전체결만 표본으로 저장한다.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/date_format.dart';
import '../data/backtest/execution_cost_observation_store.dart';
import '../domain/account/account_models.dart';
import '../domain/broker/broker_types.dart';
import '../domain/backtest/execution_cost_calibration.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';
import 'kis_provider.dart';
import 'orders_provider.dart';

DateTime? _parseBoardDate(String value) {
  final datePart = value.length >= 10 ? value.substring(0, 10) : value;
  final date = DateTime.tryParse(datePart);
  return date != null && dateDash(date) == datePart ? date : null;
}

/// [symbol]에 대한 보정 추천을 만들기 전에 새 관측을 멱등 수집한다.
///
/// 이 provider는 백테스트 실행/주문을 바꾸지 않는다. 사용자가 비용 보정
/// 추천을 열거나 갱신할 때만 계좌 스냅샷·추적 주문을 읽는다.
final executionCostRecommendationProvider = FutureProvider.autoDispose
    .family<ExecutionCostRecommendation?, String>((ref, symbol) async {
      final normalizedSymbol = symbol.trim().toUpperCase();
      if (normalizedSymbol.isEmpty) return null;
      // 현재 보유한 날짜별 종가 보드는 동파 SOXL 데이터다. 다른 종목에 이를
      // 억지로 매핑하면 정확한 orderNo 매칭이어도 잘못된 기준가가 되므로,
      // 가격 이력이 추가될 때까지 관측 수집을 명시적으로 보류한다.
      if (normalizedSymbol != 'SOXL') return null;
      final account = await ref.watch(orderAccountScopeProvider.future);
      // Mock LOC orders can be sent as ordinary limits. They cannot serve
      // as an observation of a live closing auction.
      if (account == null || account.environment != 'live') return null;
      final snapshot = await ref.watch(accountSnapshotProvider.future);
      if (snapshot == null ||
          !snapshot.hasPart(AccountQueryPart.fills) ||
          (snapshot.environment == 'real' ? 'live' : snapshot.environment) !=
              account.environment) {
        return null;
      }

      final state = await ref.watch(dongpaStateProvider.future);
      final closeByDate = <String, double>{
        for (final row in state.records)
          if (_parseBoardDate(row.date) != null && row.closePrice != null)
            dateCompact(_parseBoardDate(row.date)!): row.closePrice!,
      };
      final tracked = await ref.watch(trackedOrdersProvider.future);
      final scope = account.key;
      final store = ExecutionCostObservationStore(
        brokerScope: account.broker.storageKey,
      );
      var observations = await store.load();
      final fills = <(String?, String, String), List<FilledOrder>>{};
      for (final fill in snapshot.filledOrders) {
        final key = (
          fill.tradingDate,
          fill.exchange.toUpperCase(),
          fill.orderNo,
        );
        (fills[key] ??= []).add(fill);
      }
      if (ref.read(orderAccountScopeProvider).asData?.value?.key != scope) {
        return null;
      }
      final now = DateTime.now().toUtc();
      for (final order in tracked) {
        final exchange = order.exchange, number = order.orderNo;
        if (exchange == null || number == null) continue;
        final key = (order.tradingDate, exchange.toUpperCase(), number);
        final filled = fills[key]?.singleOrNull;
        if (filled == null || filled.symbol.toUpperCase() != normalizedSymbol) {
          continue;
        }
        final close = closeByDate[order.tradingDate];
        if (close == null) continue;
        final observation = ExecutionCostObservation.fromExactMatch(
          brokerScope: scope,
          tracked: order,
          filled: filled,
          closePrice: close,
          observedAtUtc: snapshot.fetchedAt.toUtc(),
        );
        if (observation != null) {
          observations = await store.record(observation);
        }
      }
      return recommendExecutionCost(
        observations: observations,
        brokerScope: scope,
        symbol: normalizedSymbol,
        nowUtc: now,
      );
    });
