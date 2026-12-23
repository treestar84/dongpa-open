import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_reconciliation_service.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';
import 'package:trade_bot/presentation/operations/dongpa_operating_card.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/regime_provider.dart';

class _Service extends Mock implements OrderReconciliationService {}

class _Repo extends Fake implements BrokerAccountRepository {
  @override
  bool get isMock => false;
  @override
  String get accountNo => '12345678';
  @override
  BrokerId get brokerId => BrokerId.kis;
}

class _Store extends Fake implements DongpaOperatingStore {
  _Store(this.basis);
  DongpaOperatingReviewBasis basis;
  DongpaOperatingState? saved;
  bool fail = false;
  @override
  DateTime Function() get clock =>
      () => DateTime.utc(2026, 10, 5, 10);
  @override
  Future<DongpaOperatingCheckpoint?> latest() async => null;
  @override
  Future<DongpaOperatingReviewBasis> reviewBasis() async => basis;
  @override
  Future<void> confirm({
    required DongpaOperatingReviewBasis basis,
    required DongpaOperatingState state,
    required DongpaConfig config,
    required bool costsAndAllocationConfirmed,
    required bool terminalOrdersConfirmed,
  }) async {
    if (fail) throw const BusinessError('확인 중 계좌 기록이 바뀌었습니다. 다시 대사하세요.');
    DongpaOperatingState.fromJson(state.toJson());
    saved = state;
  }
}

void main() {
  final now = DateTime.utc(2026, 10, 5, 10);
  final basis = DongpaOperatingReviewBasis(
    BrokerObservation(
      fromDate: '20261001',
      toDate: '20261005',
      observedAt: now,
      balance: const AccountBalance(
        cashUsd: 1000,
        totalEvalUsd: 0,
        unrealizedPnlUsd: 0,
        positions: [],
      ),
      fills: [],
      pending: [],
    ),
    'a' * 64,
    0,
    scope: 'fixture',
    checkpoint: null,
  );
  late _Store store;
  late _Service service;
  late _Repo repo;
  setUp(() {
    store = _Store(basis);
    service = _Service();
    repo = _Repo();
    when(
      () => service.run(repo, force: true),
    ).thenAnswer((_) async => ReconcileReport(asOf: now, findings: []));
  });
  Future<void> pump(
    WidgetTester t, {
    bool error = false,
    Future<DongpaOperatingCheckpoint?>? checkpoint,
  }) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaOperatingStoreProvider.overrideWithValue(store),
          dongpaOperatingCheckpointProvider.overrideWith(
            (ref) => checkpoint ?? Future.value(null),
          ),
          dongpaOperatingPlanProvider.overrideWith((ref) async {
            if (error) throw const BusinessError('시세를 새로고침하세요.');
            return null;
          }),
          orderReconciliationServiceProvider.overrideWithValue(service),
          activeBrokerRepositoryProvider.overrideWith((ref) async => repo),
          dongpaEffectiveConfigProvider.overrideWith(
            (ref) async => DongpaConfig.defaultConfig,
          ),
          brokerObservationProvider.overrideWith(
            (ref) async => basis.observation,
          ),
          trackedOrdersProvider.overrideWith((ref) async => []),
          haltTrippedProvider.overrideWith((ref) async => true),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              key: PageStorageKey('strategy-detail-orders'),
              child: DongpaOperatingCard(),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  DongpaOperatingReviewBasis afterManualSale({
    required int remaining,
    double cash = 424.88,
    double fillPrice = 45,
  }) {
    final previous = DongpaOperatingState(
      asOf: '20261002',
      capital: 500,
      cash: 90,
      completedDays: 2,
      season: 1,
      outsideQty: 2,
      lots: const [
        DongpaOperatingLot(
          id: 'original-lot',
          buyDate: '20261001',
          qty: 10,
          costBasis: 400.5,
          targetPrice: 45,
          stopDate: '20261012',
          evidence: '최초 매수 명세',
        ),
      ],
      note: '이전 마감',
    );
    return DongpaOperatingReviewBasis(
      BrokerObservation(
        fromDate: '20261001',
        toDate: '20261005',
        observedAt: now,
        balance: AccountBalance(
          cashUsd: cash,
          totalEvalUsd: 1000,
          unrealizedPnlUsd: 0,
          positions: [
            Position(
              symbol: 'SOXL',
              exchange: 'AMEX',
              qty: '${remaining + 2}',
              avgPrice: 40,
              evalUsd: 300,
              pnlUsd: 0,
            ),
          ],
        ),
        pending: [],
        fills: [
          FilledOrder(
            orderNo: 'SIM-S1',
            symbol: 'SOXL',
            exchange: 'AMEX',
            side: 'sell',
            ordQty: '10',
            filledQty: '${10 - remaining}',
            filledPrice: fillPrice,
            orderTime: '154500',
            tradingDate: '20261002',
          ),
        ],
      ),
      'a' * 64,
      1,
      scope: 'fixture',
      checkpoint: DongpaOperatingCheckpoint(
        id: 'fixture-parent',
        payload: {'state': previous.toJson()},
      ),
    );
  }

  Future<void> tapVisible(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Finder input(String label) => find.byWidgetPredicate(
    (w) => w is TextField && w.decoration?.labelText == label,
  );
  Future<void> type(WidgetTester t, String label, String value) async {
    final f = input(label);
    await t.ensureVisible(f);
    await t.enterText(f, value);
    await t.pump();
  }

  testWidgets(
    'checkpoint evidence opens after a scroll offset was saved before the ledger loaded',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(344, 240);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final point = Completer<DongpaOperatingCheckpoint?>();
      await pump(t, checkpoint: point.future);
      final scroll = t.state<ScrollableState>(find.byType(Scrollable)).position;
      expect(scroll.maxScrollExtent, greaterThan(0));
      scroll.jumpTo(scroll.maxScrollExtent);
      await t.pumpAndSettle();
      final card = t.element(find.byType(DongpaOperatingCard));
      expect(PageStorage.of(card).readState(card), isA<double>());
      point.complete(afterManualSale(remaining: 7).checkpoint);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await tapVisible(t, find.text('최근 원장 확인 근거'));
      expect(find.text('최초 매수 명세'), findsOneWidget);
      expect(PageStorage.of(card).readState(card), isA<double>());
    },
  );

  testWidgets(
    'manual partial sale adjusts only the chosen lot and actual cash after explicit review',
    (t) async {
      store = _Store(afterManualSale(remaining: 7));
      await pump(t);
      await tapVisible(t, find.text('실제 회차·잔액 확인'));
      expect(find.textContaining('실제 보유량보다 3주 많이 배정'), findsOneWidget);
      await tapVisible(t, find.text('최근 증권사 SOXL 체결'));
      expect(find.textContaining('매도 누적 3주'), findsOneWidget);
      await tapVisible(t, find.widgetWithText(OutlinedButton, '실제 보유로 회차 조정'));
      expect(find.textContaining('10주 → 7주'), findsOneWidget);
      await tapVisible(t, find.widgetWithText(ChoiceChip, '대금과 비용 입력'));
      await type(t, '잔여 매입대금 (USD)', '280');
      await type(t, '명세·조정 사유', '부분매도 정산 명세');
      final apply = find.widgetWithText(FilledButton, '입력에 반영');
      expect(t.widget<FilledButton>(apply).onPressed, isNull);
      await type(t, '잔여 매수비용 (USD)', '0.35');
      await tapVisible(t, find.widgetWithText(ChoiceChip, '비용 포함 총액'));
      await type(t, '잔여 총원가 (USD)', '275');
      expect(find.textContaining('조정 후 잔여 취득원가  USD 275'), findsOneWidget);
      await tapVisible(t, find.widgetWithText(ChoiceChip, '대금과 비용 입력'));
      expect(find.textContaining('조정 후 잔여 취득원가  USD 280.35'), findsOneWidget);
      await tapVisible(t, find.widgetWithText(ChoiceChip, '비용 포함 총액'));
      expect(
        t.widget<TextField>(input('잔여 총원가 (USD)')).controller!.text,
        '275',
      );
      await tapVisible(t, find.widgetWithText(ChoiceChip, '대금과 비용 입력'));
      await tapVisible(t, apply);
      expect(store.saved, isNull);
      expect(find.textContaining('보유 수량 일치'), findsOneWidget);
      await tapVisible(t, find.widgetWithText(TextButton, '실제 예수금으로 현금 조정'));
      await type(t, '동파 외 현금 (USD)', '425');
      await type(t, '명세·조정 사유', '매도비용 차감 후 예수금');
      expect(t.widget<FilledButton>(apply).onPressed, isNull);
      await type(t, '동파 외 현금 (USD)', '200');
      expect(find.textContaining('조정 후 동파 현금  USD 224.88'), findsOneWidget);
      await tapVisible(t, apply);
      for (var i = 0; i < 2; i++) {
        await tapVisible(t, find.byType(CheckboxListTile).at(i));
      }
      final save = find.widgetWithText(FilledButton, '확인 원장 저장');
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
      await type(t, '잔액·회차 확인 근거', '정규장 마감 명세');
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      for (var i = 0; i < 2; i++) {
        await tapVisible(t, find.byType(CheckboxListTile).at(i));
      }
      await tapVisible(t, save);
      final saved = store.saved!;
      expect(saved.cash, 224.88);
      expect(saved.outsideQty, 2);
      expect(saved.lots.single.id, 'original-lot');
      expect(saved.lots.single.qty, 7);
      expect(saved.lots.single.costBasis, 280.35);
      expect(saved.lots.single.evidence, contains('매수비용 USD 0.35'));
      expect(saved.note, contains('매도비용 차감 후 예수금'));
      expect(saved.lots.single.targetPrice, 45);
      expect(saved.lots.single.stopDate, '20261012');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'closing the last strategy lot preserves other holdings and a canceled draft never writes',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(344, 780);
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      store = _Store(afterManualSale(remaining: 0));
      await pump(t);
      await tapVisible(t, find.text('실제 회차·잔액 확인'));
      await tapVisible(t, find.widgetWithText(OutlinedButton, '실제 보유로 회차 조정'));
      expect(find.textContaining('10주 → 0주'), findsOneWidget);
      expect(input('잔여 총원가 (USD)'), findsNothing);
      await type(t, '명세·조정 사유', '전량 매도 명세');
      await tapVisible(t, find.widgetWithText(FilledButton, '입력에 반영'));
      expect(find.textContaining('동파 0주 + 동파 외 2주'), findsOneWidget);
      await tapVisible(t, find.widgetWithText(TextButton, '돌아가기'));
      expect(store.saved, isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a changed statement invalidates the cash calculation and a failed refresh blocks saving',
    (t) async {
      store = _Store(afterManualSale(remaining: 7));
      await pump(t);
      await tapVisible(t, find.text('실제 회차·잔액 확인'));
      await tapVisible(t, find.widgetWithText(OutlinedButton, '실제 보유로 회차 조정'));
      await type(t, '잔여 총원가 (USD)', '280.35');
      await type(t, '명세·조정 사유', '잔여 원가 명세');
      await tapVisible(t, find.widgetWithText(FilledButton, '입력에 반영'));
      await tapVisible(t, find.widgetWithText(TextButton, '실제 예수금으로 현금 조정'));
      await type(t, '동파 외 현금 (USD)', '200');
      await type(t, '명세·조정 사유', '예수금 명세');
      await tapVisible(t, find.widgetWithText(FilledButton, '입력에 반영'));
      final cashField = input('동파 배정 현금 (USD)');
      expect(t.widget<TextField>(cashField).controller!.text, '224.88');
      final refresh = find.widgetWithText(TextButton, '입력 유지하고 계좌 다시 대사');
      store.basis = afterManualSale(remaining: 7, cash: 425);
      await tapVisible(t, refresh);
      expect(t.widget<TextField>(cashField).controller!.text, isEmpty);
      expect(
        find.textContaining('최근 조회에서 현금·보유분 또는 체결 명세가 바뀌었습니다'),
        findsOneWidget,
      );
      final proof = input('회차 확인 근거');
      expect(t.widget<TextField>(proof).controller!.text, contains('잔여 원가 명세'));
      store.basis = afterManualSale(remaining: 7, cash: 425, fillPrice: 44);
      await tapVisible(t, refresh);
      expect(t.widget<TextField>(proof).controller!.text, isEmpty);
      when(
        () => service.run(repo, force: true),
      ).thenThrow(const BusinessError('조회 실패'));
      await tapVisible(t, refresh);
      for (var i = 0; i < 2; i++) {
        await tapVisible(t, find.byType(CheckboxListTile).at(i));
      }
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '확인 원장 저장'))
            .onPressed,
        isNull,
      );
      expect(store.saved, isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'opening with existing shares requires an explicit outside allocation',
    (t) async {
      final review = afterManualSale(remaining: 7);
      store = _Store(
        DongpaOperatingReviewBasis(
          review.observation,
          review.digest,
          review.revision,
          scope: review.scope,
          checkpoint: null,
        ),
      );
      await pump(t);
      await tapVisible(t, find.text('실제 회차·잔액 확인'));
      expect(
        t.widget<TextField>(input('동파 외 SOXL 수량')).controller!.text,
        isEmpty,
      );
      await tapVisible(t, find.widgetWithText(OutlinedButton, '보유 회차 추가'));
      final adjust = find.widgetWithText(OutlinedButton, '실제 보유로 회차 조정');
      await tapVisible(t, adjust);
      expect(find.text('동파 외 보유 수량을 먼저 확인하세요.'), findsOneWidget);
      await type(t, '동파 외 SOXL 수량', '2');
      await tapVisible(t, adjust);
      expect(find.textContaining('→ 7주'), findsOneWidget);
      expect(store.saved, isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'an additional buy on the same buy date updates the original lot once from the statement',
    (t) async {
      final old = afterManualSale(remaining: 7);
      store = _Store(
        DongpaOperatingReviewBasis(
          BrokerObservation(
            fromDate: '20261001',
            toDate: '20261005',
            observedAt: now,
            balance: const AccountBalance(
              cashUsd: 45,
              totalEvalUsd: 600,
              unrealizedPnlUsd: 0,
              positions: [
                Position(
                  symbol: 'SOXL',
                  exchange: 'AMEX',
                  qty: '13',
                  avgPrice: 40,
                  evalUsd: 500,
                  pnlUsd: 0,
                ),
              ],
            ),
            pending: [],
            fills: [
              FilledOrder(
                orderNo: 'SIM-B2',
                symbol: 'SOXL',
                exchange: 'AMEX',
                side: 'buy',
                ordQty: '1',
                filledQty: '1',
                filledPrice: 40.5,
                orderTime: '145000',
                tradingDate: '20261001',
              ),
            ],
          ),
          old.digest,
          old.revision,
          scope: old.scope,
          checkpoint: old.checkpoint,
        ),
      );
      await pump(t);
      await tapVisible(t, find.text('실제 회차·잔액 확인'));
      for (var attempt = 0; attempt < 2; attempt++) {
        await tapVisible(
          t,
          find.widgetWithText(OutlinedButton, '실제 보유로 회차 조정'),
        );
        await type(t, '잔여 총원가 (USD)', '441.17');
        await type(t, '명세·조정 사유', '같은 매수일 추가 체결 명세');
        await tapVisible(t, find.widgetWithText(FilledButton, '입력에 반영'));
      }
      expect(t.widget<TextField>(input('남은 수량')).controller!.text, '11');
      await type(t, '동파 배정 현금 (USD)', '40');
      for (var i = 0; i < 2; i++) {
        await tapVisible(t, find.byType(CheckboxListTile).at(i));
      }
      await tapVisible(t, find.widgetWithText(FilledButton, '확인 원장 저장'));
      final saved = store.saved!;
      expect(saved.lots.single.qty, 11);
      expect(saved.lots.single.costBasis, 441.17);
      expect(saved.note, contains('같은 매수일 추가 체결 명세'));
      expect(saved.cash, 40);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('empty state and plan errors are explicit; no order button', (
    t,
  ) async {
    await pump(t, error: true);
    expect(find.textContaining('아직 확인한 실제 원장이 없습니다'), findsOneWidget);
    expect(find.text('시세를 새로고침하세요.'), findsOneWidget);
    expect(find.text('이 주문 승인'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('unknown cash is not presented as verified zero in review', (
    t,
  ) async {
    store = _Store(
      DongpaOperatingReviewBasis(
        BrokerObservation(
          fromDate: '20261001',
          toDate: '20261005',
          observedAt: now,
          balance: const AccountBalance(
            cashUsd: 0,
            cashUsdVerified: false,
            totalEvalUsd: 0,
            unrealizedPnlUsd: 0,
            positions: [],
          ),
          fills: [],
          pending: [],
        ),
        'a' * 64,
        0,
        scope: 'fixture',
        checkpoint: null,
      ),
    );
    await pump(t);
    await t.tap(find.text('실제 회차·잔액 확인'));
    await t.pumpAndSettle();
    expect(find.textContaining('계좌 USD 현금 미확인'), findsOneWidget);
    expect(find.textContaining('계좌 USD 현금 0.00'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'review requires both attestations and saves actual user cash, not replay',
    (t) async {
      await pump(t);
      await t.tap(find.text('실제 회차·잔액 확인'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      final save = find.widgetWithText(FilledButton, '확인 원장 저장');
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      Future<void> enter(String label, String value) async {
        final field = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        );
        await t.ensureVisible(field);
        await t.enterText(field, value);
      }

      await enter('동파 배정 현금 (USD)', '90');
      await enter('완료 거래일 수', '3');
      await enter('잔액·회차 확인 근거', '실제 명세서 확인');
      for (final label in [
        '실제 비용·동파 자본과 현금·다른 자산의 배정까지 대조했습니다.',
        '브로커에서 모든 잔여 주문이 종료된 것을 확인했습니다. 접수번호가 있는 동파 미종결 기록을 종료 처리하는 데 동의합니다.',
      ]) {
        final checkbox = find.widgetWithText(CheckboxListTile, label);
        await t.ensureVisible(checkbox);
        await t.pumpAndSettle();
        await t.tap(checkbox);
        await t.pumpAndSettle();
      }
      store.fail = true;
      await t.tap(save);
      await t.pumpAndSettle();
      expect(find.text('확인 중 계좌 기록이 바뀌었습니다. 다시 대사하세요.'), findsOneWidget);
      expect(store.saved, isNull);
      store.fail = false;
      await t.tap(save);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.saved?.cash, 90);
      expect(store.saved?.lots, isEmpty);
      expect(find.textContaining('HALT 해제와 주문 승인은 별도로'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
