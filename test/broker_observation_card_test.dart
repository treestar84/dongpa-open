import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/data/orders/broker_observation_store.dart';
import 'package:trade_bot/data/orders/order_reconciliation_service.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_reconciliation.dart';
import 'package:trade_bot/presentation/history/broker_observation_card.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

class _Service extends Mock implements OrderReconciliationService {}

class _Repo extends Fake implements BrokerAccountRepository {}

void main() {
  late _Service service;
  late _Repo repo;
  final date = DateTime(2026, 10, 4);
  setUp(() {
    service = _Service();
    repo = _Repo();
  });
  Future<void> pump(
    WidgetTester t, {
    BrokerObservation? value,
    ReconcileReport? report,
    bool fail = false,
  }) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          brokerObservationProvider.overrideWith((ref) async {
            if (fail) throw StateError('disk');
            return value;
          }),
          orderReconciliationServiceProvider.overrideWithValue(service),
          activeBrokerRepositoryProvider.overrideWith((ref) async => repo),
          lastReconcileReportProvider.overrideWith((ref) => report),
          trackedOrdersProvider.overrideWith((ref) async => []),
          haltTrippedProvider.overrideWith((ref) async => true),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: BrokerObservationCard()),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('empty and storage failure explain recovery', (t) async {
    await pump(t);
    expect(find.textContaining('저장된 대사 내역이 없습니다'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await pump(t, fail: true);
    expect(find.textContaining('읽지 못했습니다'), findsOneWidget);
  });
  testWidgets(
    'actual cumulative fills display partial qty and unassigned costs',
    (t) async {
      await pump(
        t,
        value: BrokerObservation(
          fromDate: '20261001',
          toDate: '20261004',
          observedAt: date,
          balance: const AccountBalance(
            cashUsd: 1000,
            totalEvalUsd: 180,
            unrealizedPnlUsd: 0,
            positions: [],
          ),
          pending: [],
          fills: [
            FilledOrder(
              orderNo: 'B1',
              symbol: 'SOXL',
              exchange: 'AMEX',
              side: 'buy',
              ordQty: '10',
              filledQty: '6',
              filledPrice: 30,
              orderTime: '150000',
              tradingDate: '20261002',
            ),
          ],
        ),
      );
      expect(find.textContaining('6/10주'), findsOneWidget);
      expect(find.textContaining('아직 자동 배정되지 않습니다'), findsOneWidget);
    },
  );
  testWidgets('retry disables button while running, surfaces query failure', (
    t,
  ) async {
    final done = Completer<ReconcileReport?>();
    when(() => service.run(repo, force: true)).thenAnswer((_) => done.future);
    await pump(t);
    await t.tap(find.byKey(const ValueKey('reconcile-account-now')));
    await t.pump();
    expect(
      t
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('reconcile-account-now')),
          )
          .onPressed,
      isNull,
    );
    done.complete(
      ReconcileReport(
        asOf: date,
        findings: [],
        queryFailed: true,
        failureReason: '연속조회 실패',
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('연속조회 실패'), findsOneWidget);
    verify(() => service.run(repo, force: true)).called(1);
  });
  testWidgets('human confirmation is required to acknowledge broker facts', (
    t,
  ) async {
    final report = ReconcileReport(
      asOf: date,
      findings: const [
        ReconcileFinding(
          type: ReconcileDeltaType.unknownFill,
          detail: 'SOXL 6주 외부 체결',
          ackKey: 'evidence',
        ),
      ],
    );
    when(() => service.acknowledgeFindings(report)).thenAnswer((_) async {});
    when(
      () => service.run(repo, force: true),
    ).thenAnswer((_) async => ReconcileReport(asOf: date, findings: []));
    await pump(t, report: report);
    await t.tap(find.text('미확인 브로커 내역 검토'));
    await t.pumpAndSettle();
    expect(find.text('SOXL 6주 외부 체결'), findsOneWidget);
    await t.tap(find.text('돌아가기'));
    await t.pumpAndSettle();
    verifyNever(() => service.acknowledgeFindings(report));
    await t.tap(find.text('미확인 브로커 내역 검토'));
    await t.pumpAndSettle();
    await t.tap(find.text('내역을 대조했습니다'));
    await t.pumpAndSettle();
    verify(() => service.acknowledgeFindings(report)).called(1);
  });
}
