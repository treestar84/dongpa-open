import 'dart:convert';
import 'dart:io';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:timezone/data/latest.dart' as tz;

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/paper/paper_broker_repository.dart';
import 'package:trade_bot/data/paper/paper_deviation.dart';
import 'package:trade_bot/data/paper/paper_session_models.dart';
import 'package:trade_bot/data/paper/paper_session_store.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';

import 'support/fake_path_provider.dart';

/// [BrokerAccountRepository] 계약을 만족하는 시세용 fake — PaperBrokerRepository가
/// 시세류 메서드를 그대로 위임하는지 검증하는 용도.
class _FakeQuoteRepository implements BrokerAccountRepository {
  _FakeQuoteRepository({this.price = 20.0});

  double price;
  int getCurrentPriceCalls = 0;
  int getOrderableAmountCalls = 0;
  int getUsdKrwRateCalls = 0;

  @override
  BrokerId get brokerId => BrokerId.kis;

  @override
  bool get isMock => false;

  @override
  String get accountNo => 'REAL-ACCT';

  @override
  Future<AccountBalance> getBalance() =>
      throw UnimplementedError('페이퍼 레이어가 위임하지 않는 메서드');

  @override
  Future<List<PendingOrder>> getPendingOrders() =>
      throw UnimplementedError('페이퍼 레이어가 위임하지 않는 메서드');

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) => throw UnimplementedError('페이퍼 레이어가 위임하지 않는 메서드');

  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async {
    getCurrentPriceCalls++;
    return CurrentPrice(
      symbol: symbol,
      price: price,
      previousClose: price,
      changeRate: 0,
    );
  }

  @override
  Future<double> getUsdKrwRate() async {
    getUsdKrwRateCalls++;
    return 1350.0;
  }

  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    getOrderableAmountCalls++;
    return const OrderableAmount(
      currency: 'USD',
      orderableAmountUsd: 999,
      maxOrderableQty: 99,
      exchangeRate: 1350.0,
    );
  }

  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) => throw UnimplementedError('페이퍼 레이어가 위임하지 않는 메서드');

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) => throw UnimplementedError('페이퍼 레이어가 위임하지 않는 메서드');
}

void main() {
  setUpAll(tz.initializeTimeZones);
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('paper_session_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  group('PaperSessionStore', () {
    const store = PaperSessionStore(
      commissionRate: 0.0007,
      secFeeRate: 0.00003,
      initialCashUsd: 1000,
    );

    // Older sessions could already have unaffordable orders in their queue.
    Future<void> loadLegacyPending(PaperOrder order) async {
      final file = File(await AppPaths.paperSessionFile());
      final state = <String, dynamic>{
        'wallet': (await store.loadWallet()).toJson(),
        if (await file.exists())
          ...jsonDecode(await file.readAsString()) as Map<String, dynamic>,
      };
      state['queue'] = [order.toJson()];
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(state));
    }

    test('초기 지갑은 initialCashUsd로 시작하고 보유종목은 없다', () async {
      final wallet = await store.loadWallet();
      expect(wallet.cashUsd, 1000);
      expect(wallet.holdings, isEmpty);
    });

    test('매수 체결 시 수수료가 차감되고 보유종목/평균단가가 갱신된다', () async {
      final order = PaperOrder(
        id: 'PAPER-buy-1',
        submittedAt: DateTime.utc(2026, 7, 14, 14),
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'buy',
        qty: 10,
        price: 20.5,
        method: 'LOC',
        status: PaperOrderStatus.pending,
      );
      await store.appendOrder(order);

      final fills = await store.settleDay(DateTime(2026, 7, 14), 20.0);
      expect(fills, hasLength(1));
      expect(fills.first.fillPrice, 20.0);
      expect(fills.first.deviationFromClose, 0);

      final wallet = await store.loadWallet();
      final expectedAmount = 20.0 * 10;
      final expectedCommission = expectedAmount * 0.0007;
      expect(
        wallet.cashUsd,
        closeTo(1000 - expectedAmount - expectedCommission, 1e-9),
      );
      expect(wallet.holdings['SOXL']!.qty, 10);
      expect(wallet.holdings['SOXL']!.avgPrice, 20.0);

      // 미체결 큐에서 제거되었어야 한다.
      expect(await store.loadQueue(), isEmpty);
    });

    test('매수 지정가 미달이면 만료되고 큐/지갑 변화 없음', () async {
      final order = PaperOrder(
        id: 'PAPER-buy-2',
        submittedAt: DateTime.utc(2026, 7, 14, 14),
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'buy',
        qty: 10,
        price: 19.0,
        method: 'LOC',
        status: PaperOrderStatus.pending,
      );
      await store.appendOrder(order);

      final fills = await store.settleDay(DateTime(2026, 7, 14), 20.0);
      expect(fills, isEmpty);

      final wallet = await store.loadWallet();
      expect(wallet.cashUsd, 1000);
      expect(wallet.holdings, isEmpty);
      expect(await store.loadQueue(), isEmpty); // 만료되어 큐에서 제거됨
    });

    test('매도 체결 시 SEC fee 포함 수수료가 반영되고 보유수량이 줄어든다', () async {
      // 먼저 매수로 보유 상태를 만든다.
      await store.appendOrder(
        PaperOrder(
          id: 'PAPER-buy-3',
          submittedAt: DateTime.utc(2026, 7, 14, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'buy',
          qty: 10,
          price: 20.0,
          method: 'MOC',
          status: PaperOrderStatus.pending,
        ),
      );
      await store.settleDay(DateTime(2026, 7, 14), 20.0);

      await store.appendOrder(
        PaperOrder(
          id: 'PAPER-sell-1',
          submittedAt: DateTime.utc(2026, 7, 15, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'sell',
          qty: 4,
          price: 21.0,
          method: 'LOC',
          status: PaperOrderStatus.pending,
        ),
      );
      final walletBefore = await store.loadWallet();
      final fills = await store.settleDay(DateTime(2026, 7, 15), 22.0);
      expect(fills, hasLength(1));

      final walletAfter = await store.loadWallet();
      final sellAmount = 22.0 * 4;
      final expectedFee = sellAmount * 0.0007 + sellAmount * 0.00003;
      expect(
        walletAfter.cashUsd,
        closeTo(walletBefore.cashUsd + sellAmount - expectedFee, 1e-9),
      );
      expect(walletAfter.holdings['SOXL']!.qty, 6);
      // 평균단가는 유지된다(매도는 평균단가에 영향 없음).
      expect(walletAfter.holdings['SOXL']!.avgPrice, 20.0);
    });

    test('같은 날짜를 다시 정산하면 멱등 — 중복 체결/중복 수수료 없음', () async {
      await store.appendOrder(
        PaperOrder(
          id: 'PAPER-idem-1',
          submittedAt: DateTime.utc(2026, 7, 14, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'buy',
          qty: 10,
          price: 20.0,
          method: 'MOC',
          status: PaperOrderStatus.pending,
        ),
      );

      final firstFills = await store.settleDay(DateTime(2026, 7, 14), 20.0);
      expect(firstFills, hasLength(1));
      final walletAfterFirst = await store.loadWallet();

      final secondFills = await store.settleDay(DateTime(2026, 7, 14), 20.0);
      expect(secondFills, isEmpty);
      final walletAfterSecond = await store.loadWallet();

      expect(walletAfterSecond.cashUsd, walletAfterFirst.cashUsd);
      expect(
        walletAfterSecond.holdings['SOXL']!.qty,
        walletAfterFirst.holdings['SOXL']!.qty,
      );

      final history = await store.loadFillHistory();
      expect(history, hasLength(1)); // 재정산으로 이력이 중복되지 않음
    });

    test('취소 시 큐에서 제거된다', () async {
      await store.appendOrder(
        PaperOrder(
          id: 'PAPER-cancel-1',
          submittedAt: DateTime.utc(2026, 7, 14, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'buy',
          qty: 5,
          price: 20.0,
          method: 'LOC',
          status: PaperOrderStatus.pending,
        ),
      );
      expect(await store.loadQueue(), hasLength(1));

      await store.cancelOrder('PAPER-cancel-1');
      expect(await store.loadQueue(), isEmpty);
    });

    test('동시 appendOrder 2건이 모두 보존된다(write 직렬화)', () async {
      PaperOrder order(String id) => PaperOrder(
        id: id,
        submittedAt: DateTime.utc(2026, 7, 14, 14),
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'buy',
        qty: 1,
        price: 20.0,
        method: 'LOC',
        status: PaperOrderStatus.pending,
      );
      // await 없이 두 future를 동시에 발사한다. 직렬화가 없으면 두 번째
      // load-modify-save가 첫 번째 쓰기를 덮어 큐에 1건만 남는다.
      final f1 = store.appendOrder(order('PAPER-conc-1'));
      final f2 = store.appendOrder(order('PAPER-conc-2'));
      await Future.wait([f1, f2]);

      final queue = await store.loadQueue();
      expect(
        queue.map((o) => o.id),
        containsAll(['PAPER-conc-1', 'PAPER-conc-2']),
      );
      expect(queue, hasLength(2));
    });

    test('보유 초과 매도는 보유 수량으로 clamp된다(초과분 미체결)', () async {
      await store.appendOrder(
        PaperOrder(
          id: 'PAPER-oversell-buy',
          submittedAt: DateTime.utc(2026, 7, 14, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'buy',
          qty: 10,
          price: 20.0,
          method: 'MOC',
          status: PaperOrderStatus.pending,
        ),
      );
      await store.settleDay(DateTime(2026, 7, 14), 20.0);
      final walletAfterBuy = await store.loadWallet();

      // 보유 10주인데 15주 매도 요청 → 10주만 매도, 초과 5주는 체결되지 않는다.
      await loadLegacyPending(
        PaperOrder(
          id: 'PAPER-oversell-sell',
          submittedAt: DateTime.utc(2026, 7, 15, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'sell',
          qty: 15,
          price: 21.0,
          method: 'MOC',
          status: PaperOrderStatus.pending,
        ),
      );
      await store.settleDay(DateTime(2026, 7, 15), 22.0);

      final walletAfter = await store.loadWallet();
      // 보유는 전량 청산되어 사라진다(음수 수량 없음).
      expect(walletAfter.holdings.containsKey('SOXL'), isFalse);
      // 현금은 15주가 아니라 10주 매도분만 반영된다.
      final sellAmount = 22.0 * 10;
      final expectedFee = sellAmount * 0.0007 + sellAmount * 0.00003;
      expect(
        walletAfter.cashUsd,
        closeTo(walletAfterBuy.cashUsd + sellAmount - expectedFee, 1e-9),
      );
    });

    test('매수 여력(현금) 부족이면 미체결(거부) 처리되고 잔고가 보존된다', () async {
      // initialCashUsd(1000)로는 감당할 수 없는 대량 매수 주문.
      await loadLegacyPending(
        PaperOrder(
          id: 'PAPER-insufficient-1',
          submittedAt: DateTime.utc(2026, 7, 14, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'buy',
          qty: 1000,
          price: 20.0,
          method: 'MOC',
          status: PaperOrderStatus.pending,
        ),
      );

      final fills = await store.settleDay(DateTime(2026, 7, 14), 20.0);
      expect(fills, isEmpty);

      final wallet = await store.loadWallet();
      expect(wallet.cashUsd, 1000);
      expect(wallet.holdings, isEmpty);
      // 큐에서는 제거되지만(재시도 없음) 거부 사유는 세션 기록에 남는다.
      expect(await store.loadQueue(), isEmpty);

      final rejections = await store.loadRejectionLog();
      expect(rejections, hasLength(1));
      expect(rejections.first.status, PaperOrderStatus.rejected);
      expect(rejections.first.rejectionReason, isNotNull);
    });

    test('보유 초과 매도 체결 이력은 clamp된 실제 체결수량을 보고한다', () async {
      await store.appendOrder(
        PaperOrder(
          id: 'PAPER-oversell-report-buy',
          submittedAt: DateTime.utc(2026, 7, 14, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'buy',
          qty: 10,
          price: 20.0,
          method: 'MOC',
          status: PaperOrderStatus.pending,
        ),
      );
      await store.settleDay(DateTime(2026, 7, 14), 20.0);

      await loadLegacyPending(
        PaperOrder(
          id: 'PAPER-oversell-report-sell',
          submittedAt: DateTime.utc(2026, 7, 15, 14),
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'sell',
          qty: 15,
          price: 21.0,
          method: 'MOC',
          status: PaperOrderStatus.pending,
        ),
      );
      final fills = await store.settleDay(DateTime(2026, 7, 15), 22.0);
      expect(fills, hasLength(1));
      // 원 주문수량은 15주지만 실제 체결(보유수량 clamp)은 10주.
      expect(fills.first.order.qty, 15);
      expect(fills.first.filledQty, 10);
    });
  });

  test(
    'SOXL close cannot fill another symbol or an order placed after that close',
    () async {
      const store = PaperSessionStore(
        brokerScope: 'close-fixture',
        initialCashUsd: 1000,
      );
      for (final symbol in ['SOXL', 'SGOV']) {
        await store.appendOrder(
          PaperOrder(
            id: symbol,
            submittedAt: DateTime.utc(2026, 7, 14, 20, 1),
            symbol: symbol,
            exchange: 'AMEX',
            side: 'buy',
            qty: 1,
            price: 21,
            method: 'LOC',
            status: PaperOrderStatus.pending,
          ),
        );
      }
      expect(await store.settleDay(DateTime(2026, 7, 14), 20), isEmpty);
      expect(
        (await store.settleDay(DateTime(2026, 7, 15), 19)).single.order.symbol,
        'SOXL',
      );
      expect((await store.loadQueue()).single.symbol, 'SGOV');
    },
  );

  group('PaperBrokerRepository', () {
    test('동시 매수와 매도는 같은 가상 현금·주수를 두 번 예약할 수 없다', () async {
      const store = PaperSessionStore(initialCashUsd: 100);
      final inner = _FakeQuoteRepository();
      var at = DateTime.utc(2026, 7, 14, 14);
      final a = PaperBrokerRepository(
        brokerId: BrokerId.kis,
        innerRepo: inner,
        sessionStore: store,
        clock: () => at,
      );
      final b = PaperBrokerRepository(
        brokerId: BrokerId.kis,
        innerRepo: inner,
        sessionStore: store,
        clock: () => at,
      );
      Future<bool> submit(PaperBrokerRepository repo, String side) async {
        try {
          await repo.submitOrder(
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: side,
            qty: '3',
            price: '20',
          );
          return true;
        } on BusinessError {
          return false;
        }
      }

      expect(
        await Future.wait([submit(a, 'buy'), submit(b, 'buy')]),
        unorderedEquals([true, false]),
      );
      expect((await store.loadQueue()).length, 1);
      expect(await store.availableCashUsd(), closeTo(39.958, 0.000001));
      await store.settleDay(at, 20);
      at = at.add(const Duration(days: 1));
      expect(
        await Future.wait([submit(a, 'sell'), submit(b, 'sell')]),
        unorderedEquals([true, false]),
      );
      expect((await store.loadQueue()).length, 1);
      expect(inner.getOrderableAmountCalls, 0);
    });
    test(
      'BrokerAccountRepository 계약 준수 — submitOrder/getPendingOrders/cancelOrder',
      () async {
        final inner = _FakeQuoteRepository();
        const store = PaperSessionStore(
          brokerScope: 'kiwoom',
          initialCashUsd: 5000,
        );
        final repo = PaperBrokerRepository(
          brokerId: BrokerId.kiwoom,
          innerRepo: inner,
          sessionStore: store,
        );

        expect(repo.isMock, isTrue);
        expect(repo.brokerId, BrokerId.kiwoom);

        final submitted = await repo.submitOrder(
          symbol: 'SOXL',
          exchange: 'NAS',
          side: 'buy',
          qty: '10',
          price: '20.5',
          method: 'LOC',
        );
        expect(submitted.orderNo, startsWith('PAPER-'));

        final pending = await repo.getPendingOrders();
        expect(pending, hasLength(1));
        expect(pending.first.symbol, 'SOXL');

        final cancelled = await repo.cancelOrder(
          orderNo: submitted.orderNo,
          symbol: 'SOXL',
          exchange: 'NAS',
          qty: '10',
          price: '20.5',
        );
        expect(cancelled.originalOrderNo, submitted.orderNo);
        expect(await repo.getPendingOrders(), isEmpty);
      },
    );

    test('시세류 메서드는 innerRepo에 위임한다', () async {
      final inner = _FakeQuoteRepository(price: 33.3);
      const store = PaperSessionStore(
        brokerScope: 'kiwoom-quote',
        initialCashUsd: 100,
      );
      final repo = PaperBrokerRepository(
        brokerId: BrokerId.kiwoom,
        innerRepo: inner,
        sessionStore: store,
      );

      final quote = await repo.getCurrentPrice(symbol: 'SOXL', exchange: 'NAS');
      expect(quote.price, 33.3);
      expect(inner.getCurrentPriceCalls, 1);

      await repo.getUsdKrwRate();
      expect(inner.getUsdKrwRateCalls, 1);

      final available = await repo.getOrderableAmount(
        symbol: 'SOXL',
        exchange: 'NAS',
        price: '33.3',
      );
      expect(inner.getOrderableAmountCalls, 0);
      expect(available.maxOrderableQty, 3);
      expect(available.orderableAmountUsd, 100);
    });

    test('getBalance는 지갑을 현재가로 환산한다', () async {
      final inner = _FakeQuoteRepository(price: 25.0);
      const store = PaperSessionStore(
        brokerScope: 'kiwoom-balance',
        initialCashUsd: 1000,
      );
      final repo = PaperBrokerRepository(
        brokerId: BrokerId.kiwoom,
        innerRepo: inner,
        sessionStore: store,
        clock: () => DateTime.utc(2026, 7, 14, 14),
      );

      await repo.submitOrder(
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'buy',
        qty: '10',
        price: '25.0',
        method: 'MOC',
      );
      await store.settleDay(DateTime(2026, 7, 14), 20.0);

      final balance = await repo.getBalance();
      expect(
        await repo.getFilledOrders(fromDate: '20260714', toDate: '20260714'),
        hasLength(1),
      );
      expect(balance.positions, hasLength(1));
      expect(balance.positions.first.symbol, 'SOXL');
      expect(balance.positions.first.avgPrice, 20.0);
      // 현재가(25.0)로 평가한 평가금액 = qty * currentPrice
      expect(balance.totalEvalUsd, 250.0);
      expect(balance.unrealizedPnlUsd, closeTo((25.0 - 20.0) * 10, 1e-9));
    });
  });

  group('comparePaperVsActual (편차 리포트)', () {
    test('매칭 없으면 빈 리포트', () {
      final report = comparePaperVsActual(
        paperFills: const [],
        actualFills: const [],
      );
      expect(report.isEmpty, isTrue);
    });

    test('같은 종목·방향 매칭 시 체결가 편차를 계산한다', () {
      final paper = PaperOrder(
        id: 'PAPER-dev-1',
        submittedAt: DateTime.utc(2026, 7, 14, 14),
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'buy',
        qty: 10,
        price: 20.5,
        method: 'LOC',
        status: PaperOrderStatus.filled,
        fillPrice: 20.0,
        filledAt: DateTime(2026, 7, 14),
      );
      const actual = FilledOrder(
        orderNo: 'REAL-1',
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'buy',
        ordQty: '10',
        filledQty: '10',
        filledPrice: 20.05,
        orderTime: '093000',
        tradingDate: '20260714',
      );

      final report = comparePaperVsActual(
        paperFills: [paper],
        actualFills: const [actual],
      );
      expect(
        comparePaperVsActual(
          paperFills: [paper],
          actualFills: [actual, actual],
        ).isEmpty,
        isTrue,
      );
      expect(
        comparePaperVsActual(
          paperFills: [paper, paper],
          actualFills: [actual],
        ).isEmpty,
        isTrue,
      );
      expect(report.entries, hasLength(1));
      final entry = report.entries.first;
      expect(entry.deviation, closeTo(20.0 - 20.05, 1e-9));
      expect(report.avgAbsDeviationPct, greaterThan(0));
    });

    test('방향이 다르면 매칭되지 않는다', () {
      final paper = PaperOrder(
        id: 'PAPER-dev-2',
        submittedAt: DateTime.utc(2026, 7, 14, 14),
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'buy',
        qty: 10,
        price: 20.5,
        method: 'LOC',
        status: PaperOrderStatus.filled,
        fillPrice: 20.0,
        filledAt: DateTime(2026, 7, 14),
      );
      const actual = FilledOrder(
        orderNo: 'REAL-2',
        symbol: 'SOXL',
        exchange: 'NAS',
        side: 'sell',
        ordQty: '10',
        filledQty: '10',
        filledPrice: 20.05,
        orderTime: '093000',
        tradingDate: '20260714',
      );

      final report = comparePaperVsActual(
        paperFills: [paper],
        actualFills: const [actual],
      );
      expect(report.isEmpty, isTrue);
    });
  });
}
