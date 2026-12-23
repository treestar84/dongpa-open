import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_config.dart';
import 'package:trade_bot/domain/bondsgov/bond_sgov_types.dart';
import 'package:trade_bot/providers/bondsgov_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';

const _allocation = StrategyAllocation(
  strategyId: 'bond_sgov',
  enabled: true,
  maxNotional: 10000.0,
  maxSingleOrderNotional: 10000.0,
  notes: [],
);

void main() {
  group('aggregateBondSgovLedger', () {
    test('매수 2건 + 매도 1건 + 배당 1건 픽스처의 수치를 정확히 집계한다', () {
      final ledger = [
        const BondSgovLedgerEntry(
          date: '2026-06-01',
          type: BondSgovLedgerEntryType.buy,
          qty: 10,
          price: 100.0,
          amount: 1000.0,
        ),
        const BondSgovLedgerEntry(
          date: '2026-06-08',
          type: BondSgovLedgerEntryType.buy,
          qty: 10,
          price: 102.0,
          amount: 1020.0,
        ),
        // 평균단가 (1000+1020)/20 = 101.0. 5주 매도 시 원가 505 차감.
        const BondSgovLedgerEntry(
          date: '2026-06-15',
          type: BondSgovLedgerEntryType.sell,
          qty: -5,
          price: 103.0,
          amount: 515.0,
        ),
        const BondSgovLedgerEntry(
          date: '2026-06-20',
          type: BondSgovLedgerEntryType.dividend,
          qty: 0,
          price: 0,
          amount: 4.5,
        ),
      ];

      final aggregate = aggregateBondSgovLedger(ledger);

      expect(aggregate.holdingQty, 15);
      // 남은 원가 = (1000+1020) - 505 = 1515, 평단 = 1515/15 = 101.0
      expect(aggregate.avgCost, closeTo(101.0, 1e-9));
      expect(aggregate.totalDividends, closeTo(4.5, 1e-9));
      expect(aggregate.lastRebalanceDate, '2026-06-15');
    });

    test('원장이 비어 있으면 전부 0', () {
      final aggregate = aggregateBondSgovLedger(const []);
      expect(aggregate.holdingQty, 0);
      expect(aggregate.avgCost, 0.0);
      expect(aggregate.totalDividends, 0.0);
      expect(aggregate.lastRebalanceDate, isNull);
    });

    test('전량 매도 시 평단가가 0으로 리셋된다', () {
      final ledger = [
        const BondSgovLedgerEntry(
          date: '2026-06-01',
          type: BondSgovLedgerEntryType.buy,
          qty: 10,
          price: 100.0,
          amount: 1000.0,
        ),
        const BondSgovLedgerEntry(
          date: '2026-06-08',
          type: BondSgovLedgerEntryType.sell,
          qty: -10,
          price: 105.0,
          amount: 1050.0,
        ),
      ];
      final aggregate = aggregateBondSgovLedger(ledger);
      expect(aggregate.holdingQty, 0);
      expect(aggregate.avgCost, 0.0);
    });
  });

  group('bondSgovStateProvider', () {
    ProviderContainer buildContainer({
      required DateTime now,
      required List<(String, double)> priceData,
      List<BondSgovLedgerEntry> ledger = const [],
      String? lastNotifiedMonth,
      BondSgovConfig config = BondSgovConfig.defaultConfig,
    }) {
      return ProviderContainer(
        overrides: [
          dongpaNowProvider.overrideWithValue(now),
          bondSgovConfigProvider.overrideWith((ref) async => config),
          bondSgovLedgerProvider.overrideWith((ref) async => ledger),
          bondSgovPriceDataProvider.overrideWith((ref) async => priceData),
          strategyAllocationsProvider.overrideWith(
            (ref) async => const [_allocation],
          ),
          bondSgovDividendReminderProvider.overrideWith(
            (ref) async => BondSgovDividendReminderState(
              lastNotifiedMonth: lastNotifiedMonth,
            ),
          ),
        ],
      );
    }

    test('가격이 stale이면 orderLines가 빈 목록이다', () async {
      // 2026-07-24(금)이 기준일이면 최근 거래일 종가는 07-23이어야 정상.
      // 캐시 마지막 날짜를 훨씬 뒤처지게 둬 stale을 강제한다.
      final container = buildContainer(
        now: DateTime(2026, 7, 24),
        priceData: const [('2026-07-01', 50.0)],
      );
      addTearDown(container.dispose);

      final state = await container.read(bondSgovStateProvider.future);
      expect(state.orderLines, isEmpty);
    });

    test('정상 가격일 때 리밸런싱 결과가 주문라인에 그대로 반영된다', () async {
      // 2026-07-23(목)은 거래일. 어제(07-22, 수)가 최근 거래일 종가로 신선.
      // allocatedNotional=10000, cashBufferRate=0.02 → investable=9800,
      // latestClose=50 → targetQty=196. currentQty=0이면 diff=196 > band(1)
      // 이므로 매수 발생(단, 리밸런싱일 여부에 따라 hold일 수 있음 — 넉넉히
      // band를 넘는 매수 상황을 확인하는 것이 목적이므로 리밸런싱일인 월요일로
      // 날짜를 맞춘다).
      final container = buildContainer(
        now: DateTime(2026, 7, 20), // 월요일
        priceData: const [('2026-07-17', 50.0)], // 직전 거래일(금) 종가
      );
      addTearDown(container.dispose);

      final state = await container.read(bondSgovStateProvider.future);
      expect(state.orderLines, hasLength(1));
      final line = state.orderLines.single;
      expect(line.orderType, 'LOC 매수');
      expect(line.qty, 196);
      expect(line.price, 50.0);
    });

    test('배분이 비활성(enabled=false)이면 보유가 있어도 매도 라인이 생기지 않는다', () async {
      // allocatedNotional=0으로 목표수량이 0이 되면 보유분 전량 매도 라인이
      // 나가버린다 — enabled=false는 "배분 없음"이지 "전량 청산"이 아니므로
      // 사전에 차단해야 한다.
      final disabledAllocation = _allocation.copyWith(enabled: false);
      final container = ProviderContainer(
        overrides: [
          dongpaNowProvider.overrideWithValue(DateTime(2026, 7, 20)),
          bondSgovConfigProvider.overrideWith(
            (ref) async => BondSgovConfig.defaultConfig,
          ),
          bondSgovLedgerProvider.overrideWith(
            (ref) async => const [
              BondSgovLedgerEntry(
                date: '2026-01-05',
                type: BondSgovLedgerEntryType.buy,
                qty: 10,
                price: 100.0,
                amount: 1000.0,
              ),
            ],
          ),
          bondSgovPriceDataProvider.overrideWith(
            (ref) async => const [('2026-07-17', 50.0)],
          ),
          strategyAllocationsProvider.overrideWith(
            (ref) async => [disabledAllocation],
          ),
          bondSgovDividendReminderProvider.overrideWith(
            (ref) async => const BondSgovDividendReminderState(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final state = await container.read(bondSgovStateProvider.future);
      expect(state.orderLines, isEmpty);
    });

    const holdingLedger = [
      BondSgovLedgerEntry(
        date: '2026-01-05',
        type: BondSgovLedgerEntryType.buy,
        qty: 10,
        price: 100.0,
        amount: 1000.0,
      ),
    ];

    test('배당 리마인더 — 월이 바뀌면 pendingDividendReminder가 true로 리셋된다', () async {
      final container = buildContainer(
        now: DateTime(2026, 7, 24),
        priceData: const [('2026-07-23', 50.0)],
        ledger: holdingLedger,
        lastNotifiedMonth: '2026-06',
      );
      addTearDown(container.dispose);

      final state = await container.read(bondSgovStateProvider.future);
      expect(state.pendingDividendReminder, isTrue);
    });

    test('배당 리마인더 — 같은 달에 이미 확인했으면 false', () async {
      final container = buildContainer(
        now: DateTime(2026, 7, 24),
        priceData: const [('2026-07-23', 50.0)],
        ledger: holdingLedger,
        lastNotifiedMonth: '2026-07',
      );
      addTearDown(container.dispose);

      final state = await container.read(bondSgovStateProvider.future);
      expect(state.pendingDividendReminder, isFalse);
    });

    test('배당 리마인더 — 보유 수량이 0이면(한 번도 산 적 없음) 월이 바뀌어도 항상 false다', () async {
      final container = buildContainer(
        now: DateTime(2026, 7, 24),
        priceData: const [('2026-07-23', 50.0)],
        lastNotifiedMonth: '2026-06',
      );
      addTearDown(container.dispose);

      final state = await container.read(bondSgovStateProvider.future);
      expect(state.holdingQty, 0);
      expect(state.pendingDividendReminder, isFalse);
    });
  });
}
