import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/dongpa/dongpa_config.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/presentation/today/approval_ticket.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import '../integration_test/ticket_flow.dart';

void main() {
  setUpAll(tz.initializeTimeZones);
  test('an empty config uses the same public values as a clean install', () {
    expect(
      DongpaConfig.fromJson({}).toJson(),
      DongpaConfig.defaultConfig.toJson(),
    );
  });
  for (final scale in [1.0, 1.65]) {
    testWidgets(
      'review at KST morning, compare at ET open, revise quantity and switch scope ($scale×)',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        await t.binding.setSurfaceSize(const Size(320, 780));
        addTearDown(() => t.binding.setSurfaceSize(null));
        await exerciseTicket(t, scale: scale);
      },
    );
  }
  final time = DateTime.utc(2026, 11, 13, 15);
  const buy = DongpaOrderLine(
    orderType: 'BUY_LOC',
    qty: 6,
    price: 42,
    sourceDate: '2026-11-13',
  );
  const moc = DongpaOrderLine(
    orderType: 'SELL_MOC',
    qty: 6,
    price: 42,
    sourceDate: '2026-11-03',
  );
  AccountSnapshot account({
    List<String> errors = const [],
    Set<AccountQueryPart>? parts,
    bool verified = true,
    double? rate,
  }) => AccountSnapshot(
    environment: 'real',
    fetchedAt: time,
    errors: errors,
    verifiedParts: parts,
    pendingOrders: const [],
    filledOrders: const [],
    balance: AccountBalance(
      cashUsd: 1000,
      cashUsdVerified: verified,
      usdKrwReferenceRate: rate,
      totalEvalUsd: 100,
      totalEvalKrw: 140000,
      unrealizedPnlUsd: 0,
      positions: const [],
    ),
  );
  Widget card(
    DongpaOrderLine line,
    AccountSnapshot account,
    DateTime Function() clock,
  ) => ProviderScope(
    overrides: [orderClockProvider.overrideWithValue(clock)],
    child: MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: TicketAmounts(
          line: line,
          referenceClose: 40,
          snapshot: account,
          quantity: 4,
        ),
      ),
    ),
  );
  testWidgets(
    'the verified USD reference rate takes priority over inferred amounts',
    (t) async {
      await t.pumpWidget(card(buy, account(rate: 1300), () => time));
      expect(find.textContaining('₩218,400'), findsOneWidget);
      expect(find.textContaining('₩235,200'), findsNothing);
    },
  );

  testWidgets(
    'adjusted LOC amount and implied FX expire without an external rebuild',
    (t) async {
      var now = time;
      await t.pumpWidget(card(buy, account(), () => now));
      expect(find.text(r'$168.00'), findsOneWidget);
      expect(find.textContaining('₩235,200'), findsOneWidget);
      expect(find.textContaining(r'이 주문 후 잔여 약 $832.00'), findsOneWidget);
      expect(find.textContaining('+5.0%'), findsOneWidget);
      now = now.add(const Duration(minutes: 2));
      await t.pump(const Duration(minutes: 2));
      await t.pump();
      expect(find.text('최근 예수금 확인 필요'), findsOneWidget);
      expect(find.text('원화 환산 불가'), findsOneWidget);
      expect(find.textContaining(r'이 주문 후 잔여 약 $832.00'), findsNothing);
    },
  );
  testWidgets(
    'partial, unverified and future account evidence cannot imply spendable cash',
    (t) async {
      for (final item in [
        account(parts: {AccountQueryPart.pending}),
        account(verified: false),
        account(errors: ['unavailable']),
      ]) {
        await t.pumpWidget(card(buy, item, () => time));
        expect(find.text('최근 예수금 확인 필요'), findsOneWidget);
        expect(find.textContaining('잔여'), findsNothing);
      }
      await t.pumpWidget(
        card(buy, account(), () => time.subtract(const Duration(seconds: 1))),
      );
      expect(find.text('원화 환산 불가'), findsOneWidget);
    },
  );
  testWidgets('MOC never presents historical entry as executable proceeds', (
    t,
  ) async {
    await t.pumpWidget(card(moc, account(), () => time));
    expect(find.textContaining('체결 금액 미정'), findsOneWidget);
    expect(find.textContaining(r'$'), findsNothing);
    expect(find.textContaining('₩'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
  });
}
