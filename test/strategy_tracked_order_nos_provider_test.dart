// strategyTrackedOrderNosProvider 단위 테스트(2026-07-27, PendingOrderCancelSection
// 전략별 미체결 식별 보완). strategyId·phase(open만)·orderNo 존재 여부로
// 정확히 필터링하는지 검증한다.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/orders/tracked_order_store.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/providers/broker_provider.dart';

class _FakeTrackedOrderStore extends TrackedOrderStore {
  _FakeTrackedOrderStore(this.orders) : super();

  final List<TrackedOrder> orders;

  @override
  Future<List<TrackedOrder>> load() async => List.of(orders);
}

TrackedOrder _order({
  required String id,
  required OrderPhase phase,
  String? strategyId,
  String? orderNo,
  String? tradingDate,
}) => TrackedOrder(
  id: id,
  phase: phase,
  method: 'LOC',
  side: OrderSide.buy,
  qty: 1,
  price: 10,
  createdAt: DateTime(2026, 7, 27),
  strategyId: strategyId,
  orderNo: orderNo,
  tradingDate: tradingDate,
);

void main() {
  test('strategyId·phase(open)·orderNo 존재 조건을 모두 만족하는 것만 반환한다', () async {
    final store = _FakeTrackedOrderStore([
      _order(
        id: '1',
        phase: OrderPhase.submitted,
        strategyId: 'breakout_soxl',
        orderNo: 'A',
      ),
      _order(
        id: '2',
        phase: OrderPhase.partiallyFilled,
        strategyId: 'breakout_soxl',
        orderNo: 'B',
      ),
      // 다른 전략 — 제외되어야 함.
      _order(
        id: '3',
        phase: OrderPhase.submitted,
        strategyId: 'dongpa_soxl',
        orderNo: 'C',
      ),
      // 종결 상태(filled) — 제외되어야 함.
      _order(
        id: '4',
        phase: OrderPhase.filled,
        strategyId: 'breakout_soxl',
        orderNo: 'D',
      ),
      // orderNo 없음(제출 응답 전) — 제외되어야 함.
      _order(id: '5', phase: OrderPhase.submitted, strategyId: 'breakout_soxl'),
      _order(
        id: 'old-day',
        phase: OrderPhase.submitted,
        strategyId: 'breakout_soxl',
        orderNo: 'OLD',
        tradingDate: '20260724',
      ),
    ]);

    final container = ProviderContainer(
      overrides: [
        trackedOrderStoreProvider.overrideWithValue(store),
        orderClockProvider.overrideWithValue(() => DateTime(2026, 7, 27)),
      ],
    );
    addTearDown(container.dispose);

    final result = await container.read(
      strategyTrackedOrderNosProvider('breakout_soxl').future,
    );

    expect(result, {'A', 'B'});
  });

  test('해당 전략의 열린 주문이 없으면 빈 집합을 반환한다', () async {
    final store = _FakeTrackedOrderStore(const []);
    final container = ProviderContainer(
      overrides: [trackedOrderStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);

    final result = await container.read(
      strategyTrackedOrderNosProvider('bond_sgov').future,
    );

    expect(result, isEmpty);
  });
}
