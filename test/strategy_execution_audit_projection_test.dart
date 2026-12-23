import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/strategy/strategy_execution_audit.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';

void main() {
  test(
    'active strategy selection falls back to dongpa when none operating',
    () {
      final projection = buildStrategyExecutionAuditProjection(
        filledOrders: const [],
        positions: const [],
        runStates: const [
          StrategyRunState(
            strategyId: 'legacy_accumulation',
            mode: 'preview_only',
            notes: [],
          ),
          StrategyRunState(
            strategyId: 'dongpa_soxl',
            mode: 'preview_only',
            notes: [],
          ),
        ],
        context: _context(strategyQty: 25),
      );

      expect(projection.title, '동파법 SOXL 기준 실행 해석');
      expect(projection.contextLabel, '동파 전략 운용 원장');
      expect(projection.protectionNote, 'KIS 체결은 별도 감사로 보관');
    },
  );

  test('account quantity above strategy quantity is marked overfilled', () {
    final projection = buildStrategyExecutionAuditProjection(
      filledOrders: const [_buyFill],
      positions: const [
        Position(
          symbol: 'SOXL',
          exchange: 'NASD',
          qty: '30',
          avgPrice: 36,
          evalUsd: 1080,
          pnlUsd: 0,
        ),
      ],
      runStates: const [
        StrategyRunState(
          strategyId: 'dongpa_soxl',
          mode: 'operating',
          notes: [],
        ),
      ],
      context: _context(strategyQty: 25),
    );

    expect(projection.accountQty, 30);
    expect(projection.strategyQty, 25);
    expect(projection.statusLabel, '초과 보유 상태');
  });

  test(
    'zero strategy quantity with account holdings is flagged separately',
    () {
      final projection = buildStrategyExecutionAuditProjection(
        filledOrders: const [],
        positions: const [
          Position(
            symbol: 'SOXL',
            exchange: 'NASD',
            qty: '3',
            avgPrice: 36,
            evalUsd: 108,
            pnlUsd: 0,
          ),
        ],
        runStates: const [],
        context: _context(strategyQty: 0),
      );

      expect(projection.statusLabel, '전략 외 보유 확인');
    },
  );
}

const _buyFill = FilledOrder(
  orderNo: 'F-buy',
  symbol: 'SOXL',
  exchange: 'NASD',
  side: 'buy',
  ordQty: '18',
  filledQty: '18',
  filledPrice: 36,
  orderTime: '093000',
);

StrategyExecutionContext _context({required int strategyQty}) =>
    StrategyExecutionContext(
      strategyId: 'dongpa_soxl',
      symbol: 'SOXL',
      strategyQty: strategyQty,
      contextLabel: '동파 전략 운용 원장',
      protectionNote: 'KIS 체결은 별도 감사로 보관',
      referenceOrderPrice: 35,
      referenceMode: 'AG',
      referenceSeason: 2,
      referenceWeek: 5,
    );
