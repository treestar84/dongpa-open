import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_day_settlement.dart';
import 'package:trade_bot/domain/dongpa/dongpa_settlement.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';

void main() {
  final config = DongpaConfig.defaultConfig.copyWith(initialCapital: 13000);
  final opening = DongpaLedger.initial(config, '20261002');
  test(
    'actual overdue MOC settles frozen lot with exact net cash and realized loss',
    () {
      final state = DongpaOperatingState(
        asOf: '20261007',
        capital: 1000,
        cash: 700,
        completedDays: 5,
        season: 1,
        outsideQty: 0,
        note: 'verified missed sells',
        lots: const [
          DongpaOperatingLot(
            id: 'lot',
            buyDate: '20261001',
            qty: 7,
            costBasis: 280,
            targetPrice: 42,
            stopDate: '20261005',
            evidence: 'statement',
          ),
        ],
      );
      const sell = DongpaOperatingLine(
        id: 'sell:20261001',
        lotId: 'lot',
        side: 'sell',
        qty: 7,
        price: 0,
        method: 'MOC',
      );
      final result = settleDongpaDay(
        opening: DongpaLedger(
          state: state,
          realizedHistory: const ['0', '0', '0', '0', '0'],
          withdrawalRenewals: 0,
          hasEverHeld: true,
        ),
        config: config,
        date: '20261008',
        mode: DongpaMode.safe,
        lines: const [sell],
        statements: const [
          ExecutionStatement(
            orderId: 'actual',
            lineId: 'sell:20261001',
            date: '20261008',
            side: 'sell',
            orderedQty: 7,
            filledQty: 7,
            grossUsd: '245',
            status: ExecutionStatus.filled,
            costs: ExecutionCosts(
              orderId: 'actual',
              date: '20261008',
              filledQty: 7,
              grossUsd: '245',
              commissionUsd: '1',
              secUsd: '0',
              otherUsd: '0',
              source: ExecutionCostSource.brokerStatement,
              evidence: 'fixture',
            ),
          ),
        ],
        closingCashUsd: '944',
        closingQty: 0,
      );
      expect(result.ledger.state.lots, isEmpty);
      expect(result.realizedUsd, '-36');
      expect(result.feesUsd, '1');
    },
  );
  const line = DongpaOperatingLine(
    id: 'buy:20261005',
    side: 'buy',
    qty: 63,
    price: 41.2,
    method: 'LOC',
  );
  test('missing costs are review required, never zero commission', () {
    final statement = ExecutionStatement(
      orderId: 'order1',
      lineId: line.id,
      date: '20261005',
      side: 'buy',
      orderedQty: 63,
      filledQty: 63,
      grossUsd: '2520',
      status: ExecutionStatus.filled,
      costs: null,
    );
    expect(
      () => settleDongpaDay(
        opening: opening,
        config: config,
        date: '20261005',
        mode: DongpaMode.safe,
        lines: [line],
        statements: [statement],
        closingCashUsd: '10480',
        closingQty: 63,
        paper: true,
      ),
      throwsA(isA<SettlementReviewRequired>()),
    );
  });
  ExecutionStatement fullBuy({
    ExecutionCostSource source = ExecutionCostSource.brokerStatement,
  }) => ExecutionStatement(
    orderId: 'buy1',
    lineId: line.id,
    date: '20261005',
    side: 'buy',
    orderedQty: 63,
    filledQty: 63,
    grossUsd: '2520',
    status: ExecutionStatus.filled,
    costs: ExecutionCosts(
      orderId: 'buy1',
      date: '20261005',
      filledQty: 63,
      grossUsd: '2520',
      commissionUsd: '1.764',
      secUsd: '0',
      otherUsd: '0',
      source: source,
      evidence: '증빙 B1',
    ),
  );
  test('confirmed cost compounds into lot basis and net proceeds exactly', () {
    final bought = settleDongpaDay(
      opening: opening,
      config: config,
      date: '20261005',
      mode: DongpaMode.safe,
      lines: [line],
      statements: [fullBuy()],
      closingCashUsd: '10478.24',
      closingQty: 63,
    );
    final lot = bought.ledger.state.lots.single;
    expect(lot.costBasis, 2521.764);
    expect(lot.targetPrice, 40.08);
    final sell = DongpaOperatingLine(
      id: 'sell:20261005',
      side: 'sell',
      qty: 63,
      price: 40.08,
      method: 'LOC',
      lotId: lot.id,
    );
    final statement = ExecutionStatement(
      orderId: 'sell1',
      lineId: sell.id,
      date: '20261006',
      side: 'sell',
      orderedQty: 63,
      filledQty: 63,
      grossUsd: '2583',
      status: ExecutionStatus.filled,
      costs: const ExecutionCosts(
        orderId: 'sell1',
        date: '20261006',
        filledQty: 63,
        grossUsd: '2583',
        commissionUsd: '1.8081',
        secUsd: '0.01',
        otherUsd: '0.03',
        source: ExecutionCostSource.brokerStatement,
        evidence: '증빙 S1',
      ),
    );
    final sold = settleDongpaDay(
      opening: bought.ledger,
      config: config,
      date: '20261006',
      mode: DongpaMode.safe,
      lines: [sell],
      statements: [statement],
      closingCashUsd: '13059.39',
      closingQty: 0,
    );
    expect(sold.ledger.state.lots, isEmpty);
    expect(sold.realizedUsd, '59.39');
    expect(sold.feesUsd, '1.8481');
  });
  test(
    'paper assumptions, fee mismatch and wrong currency cannot settle actual cash',
    () {
      expect(
        () => settleDongpaDay(
          opening: opening,
          config: config,
          date: '20261005',
          mode: DongpaMode.safe,
          lines: [line],
          statements: [fullBuy(source: ExecutionCostSource.paperAssumption)],
          closingCashUsd: '10478.24',
          closingQty: 63,
        ),
        throwsA(isA<SettlementReviewRequired>()),
      );
      for (final change in [
        (Map<String, dynamic> j) {
          j['currency'] = 'KRW';
        },
        (Map<String, dynamic> j) {
          (j['costs'] as Map)['orderId'] = 'other';
        },
        (Map<String, dynamic> j) {
          (j['costs'] as Map)['filledQty'] = 62;
        },
        (Map<String, dynamic> j) {
          (j['costs'] as Map)['grossUsd'] = '2521';
        },
        (Map<String, dynamic> j) {
          (j['costs'] as Map)['otherUsd'] = '-0.01';
        },
      ]) {
        final json = fullBuy().toJson();
        change(json);
        expect(
          () => settleDongpaDay(
            opening: opening,
            config: config,
            date: '20261005',
            mode: DongpaMode.safe,
            lines: [line],
            statements: [ExecutionStatement.fromJson(json)],
            closingCashUsd: '10478.24',
            closingQty: 63,
          ),
          throwsA(isA<SettlementReviewRequired>()),
        );
      }
    },
  );
  test(
    'quantity mismatch, duplicate cumulative statements and partials never advance the ledger',
    () {
      for (final qty in [0, 62, 64]) {
        final json = fullBuy().toJson();
        json['filledQty'] = qty;
        expect(
          () => settleDongpaDay(
            opening: opening,
            config: config,
            date: '20261005',
            mode: DongpaMode.safe,
            lines: [line],
            statements: [ExecutionStatement.fromJson(json)],
            closingCashUsd: '10478.24',
            closingQty: qty,
          ),
          throwsA(isA<SettlementReviewRequired>()),
        );
      }
      expect(
        () => settleDongpaDay(
          opening: opening,
          config: config,
          date: '20261005',
          mode: DongpaMode.safe,
          lines: [line],
          statements: [fullBuy(), fullBuy()],
          closingCashUsd: '10478.24',
          closingQty: 63,
        ),
        throwsA(isA<SettlementReviewRequired>()),
      );
      expect(opening.state.cash, 13000);
      expect(opening.state.completedDays, 0);
    },
  );
  test(
    'renewal needs known full history; actual renewal remains human confirmed',
    () {
      final day9 = DongpaLedger(
        state: DongpaOperatingState(
          asOf: '20261002',
          capital: 13000,
          cash: 13000,
          completedDays: 9,
          season: 1,
          outsideQty: 0,
          lots: [],
          note: 'known balance, incomplete history',
        ),
        realizedHistory: [],
        withdrawalRenewals: 0,
        hasEverHeld: false,
      );
      for (final paper in [true, false]) {
        expect(
          () => settleDongpaDay(
            opening: day9,
            config: config,
            date: '20261005',
            mode: DongpaMode.safe,
            lines: [],
            statements: [],
            closingCashUsd: '13000',
            closingQty: 0,
            paper: paper,
          ),
          throwsA(isA<SettlementReviewRequired>()),
        );
      }
    },
  );
  test('invalid numeric costs never become zero', () {
    for (final amount in [
      'NaN',
      'Infinity',
      '',
      '-1',
      '100000000000',
      '0.1234567890123',
    ]) {
      expect(
        () => settlementMoney(amount),
        throwsA(isA<SettlementReviewRequired>()),
      );
    }
    expect(settlementMoney('0').toString(), '0');
  });
}
