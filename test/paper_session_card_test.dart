import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/paper/paper_deviation.dart';
import 'package:trade_bot/data/paper/paper_session_models.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/presentation/operations/paper_session_card.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/paper_provider.dart';

PaperOrder _order({
  String side = 'buy',
  int qty = 10,
  double price = 40,
  DateTime? filledAt,
  PaperOrderStatus status = PaperOrderStatus.filled,
}) => PaperOrder(
  id: 'o-$side-$qty',
  submittedAt: DateTime(2026, 5, 15),
  symbol: 'SOXL',
  exchange: 'NASD',
  side: side,
  qty: qty,
  price: price,
  method: 'LOC',
  status: status,
  fillPrice: status == PaperOrderStatus.filled ? price : null,
  filledAt: status == PaperOrderStatus.filled
      ? (filledAt ?? DateTime(2026, 5, 15))
      : null,
);

Future<void> _pump(
  WidgetTester tester, {
  required String dongpaMode,
  PaperWallet? wallet,
  List<PaperOrder> queue = const [],
  List<PaperFillReport> fills = const [],
  DeviationReport deviation = const DeviationReport(),
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        strategyRunStatesProvider.overrideWith(
          (ref) async => [
            StrategyRunState(
              strategyId: 'dongpa_soxl',
              mode: dongpaMode,
              notes: const [],
            ),
          ],
        ),
        paperWalletProvider.overrideWith(
          (ref) async =>
              wallet ?? const PaperWallet(cashUsd: 9000, holdings: {}),
        ),
        paperQueueProvider.overrideWith((ref) async => queue),
        paperFillHistoryProvider.overrideWith((ref) async => fills),
        paperDeviationProvider.overrideWith((ref) async => deviation),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: PaperSessionCard())),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('paper card is hidden when dongpa is not paper_enabled', (
    tester,
  ) async {
    await _pump(tester, dongpaMode: 'operating');
    expect(find.byKey(const ValueKey('paper-session-card')), findsNothing);
    expect(find.text('페이퍼 세션'), findsNothing);
  });

  testWidgets('paper card shows wallet summary when paper_enabled', (
    tester,
  ) async {
    await _pump(
      tester,
      dongpaMode: 'paper_enabled',
      wallet: const PaperWallet(
        cashUsd: 8500,
        holdings: {
          'SOXL': PaperHolding(qty: 12, avgPrice: 40, exchange: 'NASD'),
        },
      ),
      queue: [_order(side: 'sell', qty: 5, status: PaperOrderStatus.pending)],
      fills: [
        PaperFillReport(
          order: _order(side: 'buy', qty: 12, price: 40),
          fillPrice: 40,
          deviationFromClose: 0,
        ),
      ],
    );

    expect(find.byKey(const ValueKey('paper-session-card')), findsOneWidget);
    expect(find.text('페이퍼 세션'), findsOneWidget);
    expect(find.textContaining(r'$8,500.00'), findsOneWidget);
    expect(find.text('12주'), findsOneWidget);
    expect(find.textContaining('미체결 1건 · 체결 이력 1건'), findsOneWidget);
  });

  testWidgets('tapping paper card opens fill history + deviation modal', (
    tester,
  ) async {
    await _pump(
      tester,
      dongpaMode: 'paper_enabled',
      wallet: const PaperWallet(
        cashUsd: 8500,
        holdings: {
          'SOXL': PaperHolding(qty: 12, avgPrice: 40, exchange: 'NASD'),
        },
      ),
      fills: [
        PaperFillReport(
          order: _order(side: 'buy', qty: 12, price: 40),
          fillPrice: 40,
          deviationFromClose: 0,
        ),
      ],
      deviation: const DeviationReport(
        entries: [
          DeviationEntry(
            symbol: 'SOXL',
            side: 'buy',
            paperFillPrice: 40,
            actualFillPrice: 40.2,
          ),
        ],
      ),
    );

    await tester.tap(find.byKey(const ValueKey('paper-session-card')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('paper-session-detail-title')),
      findsOneWidget,
    );
    expect(find.textContaining('편차 리포트'), findsOneWidget);
    expect(find.textContaining('실계좌'), findsWidgets);
  });

  testWidgets('deviation section omitted when report empty', (tester) async {
    await _pump(
      tester,
      dongpaMode: 'paper_enabled',
      wallet: const PaperWallet(cashUsd: 8500, holdings: {}),
      fills: [
        PaperFillReport(
          order: _order(side: 'buy', qty: 12, price: 40),
          fillPrice: 40,
          deviationFromClose: 0,
        ),
      ],
    );

    await tester.tap(find.byKey(const ValueKey('paper-session-card')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('paper-session-detail-title')),
      findsOneWidget,
    );
    expect(find.textContaining('편차 리포트'), findsNothing);
  });
}
