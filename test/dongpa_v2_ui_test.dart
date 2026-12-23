import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa_v2/dongpa_v2_engine.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_types.dart';
import 'package:trade_bot/presentation/operations/dongpa_v2_operation_view.dart';
import 'package:trade_bot/presentation/widgets/currency_toggle_button.dart';
import 'package:trade_bot/providers/currency_provider.dart';
import 'package:trade_bot/providers/dongpa_v2_provider.dart';

void main() {
  testWidgets('V2 screen exposes shadow results without a submit control', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(700, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = DongpaV2Settings(
      startDate: DateTime(2025, 1, 2),
      initialCapital: 10000,
      periods: [DongpaV2ConfigPeriod.standardDefault],
    );
    final state = const DongpaV2Engine().build(
      settings: settings,
      prices: [
        DongpaV2PriceBar(date: DateTime(2024, 12, 31), close: 100),
        DongpaV2PriceBar(date: DateTime(2025, 1, 2), close: 100),
        DongpaV2PriceBar(date: DateTime(2025, 1, 3), close: 99),
      ],
      rsiPrices: const [],
      suppliedWeeklyRsi: [
        (DateTime(2024, 12, 21), DateTime(2024, 12, 27), 55),
        (DateTime(2024, 12, 28), DateTime(2025, 1, 3), 56),
      ],
      asOfDate: DateTime(2025, 1, 3),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaV2SettingsProvider.overrideWith((ref) async => settings),
          dongpaV2StateProvider.overrideWith((ref) async => state),
          usdKrwRateProvider.overrideWith(
            (ref) => UsdKrwRateInfo(
              rate: 1300,
              source: 'scenario mock',
              fetchedAt: DateTime(2025, 1, 3),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: const [CurrencyToggleButton()]),
            body: const DongpaV2OperationView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('dongpa-v2-shadow-only-message')),
      findsOneWidget,
    );
    expect(find.textContaining('브로커 제출이 구조적으로 금지'), findsOneWidget);
    expect(find.textContaining('실행 불가'), findsOneWidget);
    expect(find.textContaining('주문 실행'), findsNothing);
    expect(find.textContaining('주문 제출'), findsNothing);
    expect(find.text('초기자본 (USD)'), findsOneWidget);
    expect(find.text(r'$10,000.00'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('currency-toggle')));
    await tester.pumpAndSettle();

    expect(find.text('초기자본 (KRW)'), findsOneWidget);
    expect(find.text('₩13,000,000'), findsWidgets);
    expect(
      find.textContaining('표시 환율 1 USD = ₩1300 기준 (scenario mock)'),
      findsOneWidget,
    );
  });

  testWidgets('MOC preview is labeled as market close, not a limit price', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(700, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = _mocSettings();
    final state = const DongpaV2Engine().build(
      settings: settings,
      prices: [
        DongpaV2PriceBar(date: DateTime(2024, 12, 31), close: 100),
        DongpaV2PriceBar(date: DateTime(2025, 1, 2), close: 100),
      ],
      rsiPrices: const [],
      suppliedWeeklyRsi: [
        (DateTime(2024, 12, 21), DateTime(2024, 12, 27), 55),
        (DateTime(2024, 12, 28), DateTime(2025, 1, 2), 56),
      ],
      asOfDate: DateTime(2025, 1, 2),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dongpaV2SettingsProvider.overrideWith((ref) async => settings),
          dongpaV2StateProvider.overrideWith((ref) async => state),
        ],
        child: const MaterialApp(home: Scaffold(body: DongpaV2OperationView())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('SELL MOC'), findsOneWidget);
    expect(find.textContaining('시장종가 (매수 기준'), findsOneWidget);
  });
}

DongpaV2Settings _mocSettings() => DongpaV2Settings(
  startDate: DateTime(2025, 1, 2),
  initialCapital: 10000,
  periods: [
    DongpaV2ConfigPeriod(
      effectiveDate: DateTime(2025, 1, 1),
      maxHorses: 1,
      profitCompoundRate: 0.75,
      lossCompoundRate: 0.3,
      monthlyWithdrawalRate: 0,
      monthlyWithdrawalDay: 20,
      commissionRate: 0,
      secFeeRate: 0,
      renewalPeriod: 10,
      aggressiveBuyRate: 0,
      aggressiveSellRate: 0.1,
      aggressiveHoldDays: 1,
      safeBuyRate: 0,
      safeSellRate: 0.1,
      safeHoldDays: 1,
    ),
  ],
);
