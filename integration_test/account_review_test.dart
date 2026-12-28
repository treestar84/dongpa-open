import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:trade_bot/app.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/data/orders/cancellation_journal.dart';
import 'package:trade_bot/data/orders/sqlite_tracked_order_store.dart';
import 'package:trade_bot/data/persistence/db/app_database.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/security_settings.dart';
import 'package:trade_bot/domain/dongpa/dongpa_operating_state.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/domain/orders/order_lifecycle.dart';
import 'package:trade_bot/presentation/account/account_tab.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/providers/dongpa_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';
import 'package:trade_bot/providers/paper_provider.dart';
import 'package:trade_bot/providers/security_provider.dart';
import 'package:trade_bot/providers/session_provider.dart';

class _Offline extends HttpOverrides {
  int calls = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    calls++;
    throw StateError('Account QA is offline');
  }
}

/// A synthetic "live" identity exercises the production account branches.
/// The adapter does not have credentials, IPC or a networking implementation.
class _Fixture extends Fake implements BrokerAccountRepository {
  @override
  String get accountNo => 'QA000000';
  @override
  BrokerId get brokerId => BrokerId.kis;
  @override
  bool get isMock => false;
  int lookups = 0, mutations = 0;

  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    lookups++;
    throw StateError('Review must not submit or query');
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    mutations++;
    throw StateError('No mutations allowed in account review');
  }
}

const _scope = OrderAccountScope(
  broker: BrokerId.kis,
  accountId: 'review-qa',
  environment: 'live',
);
final _stamp = DateTime.utc(2026, 12, 28, 16);

TrackedOrder _order(String number) => TrackedOrder(
  id: 'qa-$number',
  orderNo: number,
  phase: OrderPhase.submitted,
  method: 'LOC',
  side: OrderSide.buy,
  qty: 4,
  price: 40,
  symbol: 'SOXL',
  exchange: 'AMEX',
  createdAt: _stamp.subtract(const Duration(minutes: 5)),
  strategyId: 'dongpa_soxl',
  tradingDate: '20261228',
);

AccountSnapshot _statement(_Fixture broker) => AccountSnapshot(
  scopeKey: _scope.key,
  sourceToken: accountSourceToken(broker),
  environment: 'real',
  fetchedAt: _stamp,
  displayUsdKrwRate: 1320,
  balance: const AccountBalance(
    cashUsd: 1600,
    totalEvalUsd: 2000,
    reportedStockTotalUsd: '2000.00',
    unrealizedPnlUsd: 50,
    positions: [
      Position(
        symbol: 'SOXL',
        exchange: 'AMEX',
        qty: '30',
        orderableQty: '0',
        avgPrice: 38,
        currentPrice: 40,
        evalUsd: 1200,
        pnlUsd: 60,
      ),
      Position(
        symbol: 'QQQ',
        exchange: 'NASD',
        qty: '10',
        avgPrice: 81,
        evalUsd: 800,
        pnlUsd: -10,
      ),
    ],
  ),
  pendingOrders: const [
    PendingOrder(
      orderNo: 'QA88',
      symbol: 'SOXL',
      exchange: 'AMEX',
      qty: '4',
      remainingQty: '4',
      price: 40,
      side: 'buy',
      orderTime: '105500',
      tradingDate: '20261228',
    ),
  ],
  filledOrders: [
    for (final i in [1, 2])
      FilledOrder(
        orderNo: 'F$i',
        symbol: 'QQQ',
        exchange: 'NASD',
        side: 'sell',
        ordQty: '$i',
        filledQty: '$i',
        filledPrice: 80,
        orderTime: '100100',
        tradingDate: '20261228',
      ),
  ],
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  zones.initializeTimeZones();
  final offline = _Offline();
  HttpOverrides.global = offline;
  testWidgets(
    'read-only account review: SQLite scope, order evidence, holdings and expired approval',
    (t) async {
      final path =
          '${await getDatabasesPath()}/account-review-${DateTime.now().microsecondsSinceEpoch}.db';
      final db = await AppDatabase.open(path: path);
      final router = createTradeRouter(initialLocation: '/account');
      var now = _stamp;
      var reads = 0;
      final broker = _Fixture();
      final attached = StateProvider<bool>((_) => false);
      final checkpoint = DongpaOperatingCheckpoint(
        id: 'qa-checkpoint',
        payload: {
          'state': DongpaOperatingState(
            asOf: '20261224',
            capital: 3000,
            cash: 1600,
            completedDays: 1,
            season: 1,
            outsideQty: 30,
            lots: [],
            note: 'Offline QA',
          ).toJson(),
        },
      );
      Future<void> settle() async {
        await t.pump();
        await t.pumpAndSettle(
          const Duration(milliseconds: 80),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 12),
        );
      }

      Future<void> until(Finder target) async {
        for (var i = 0; i < 90; i++) {
          await t.pump(const Duration(milliseconds: 90));
          if (target.evaluate().isNotEmpty) {
            await settle();
            return;
          }
        }
        fail('No $target');
      }

      void stage(String step) {
        expect(t.takeException(), isNull, reason: step);
        expect(offline.calls, 0);
        expect(broker.mutations, 0);
        debugPrint('ACCOUNT_REVIEW $step');
      }

      Finder key(String name) => find.byKey(ValueKey(name));
      Future<void> reveal(Finder target, {bool up = false}) async {
        if (target.evaluate().isEmpty) {
          await t.scrollUntilVisible(
            target,
            up ? -260 : 260,
            scrollable: find
                .byWidgetPredicate(
                  (w) =>
                      w is Scrollable && w.axisDirection == AxisDirection.down,
                )
                .first,
            maxScrolls: 25,
          );
        }
        await Scrollable.ensureVisible(t.element(target), alignment: .45);
        await settle();
      }

      Future<void> tap(Finder target) async {
        await reveal(target);
        await t.tap(target);
        await settle();
      }

      Future<void> search(String name, String text) async {
        final field = key(name);
        await reveal(field);
        await t.enterText(field, text);
        await t.pump();
        expect(t.widget<TextField>(field).controller!.text, text, reason: name);
        FocusManager.instance.primaryFocus?.unfocus();
        // enterText caches the last editable even after losing focus.
        t.binding.focusedEditable = null;
        await settle();
        expect(
          t.widget<TextField>(field).controller!.text,
          text,
          reason: '$name after unfocus',
        );
      }

      try {
        for (final scope in [
          _scope,
          const OrderAccountScope(
            broker: BrokerId.kis,
            accountId: 'foreign-qa',
            environment: 'live',
          ),
        ]) {
          final journal = SqliteTrackedOrderStore(
            scope: () async => scope,
            database: () async => db,
          );
          if (scope == _scope) {
            await journal.append(_order('QA88'));
            await journal.append(_order('QA99'));
          } else {
            await journal.append(_order('FOREIGN'));
          }
        }
        final before = await db.query('order_journal', orderBy: 'scope,id');
        expect(before, hasLength(3));
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              orderDatabaseOpenerProvider.overrideWithValue(() async => db),
              securitySettingsProvider.overrideWith(
                (_) async => const SecuritySettings(
                  appLockEnabled: false,
                  screenProtectionEnabled: false,
                ),
              ),
              orderAccountScopeProvider.overrideWith((_) async => _scope),
              confirmedBrokerProvider.overrideWith((_) async => BrokerId.kis),
              activeBrokerConfigStatusProvider.overrideWith(
                (_) async => const BrokerConfigStatus(
                  brokerId: BrokerId.kis,
                  isConfigured: true,
                  environment: 'real',
                  accountMask: '****0000',
                ),
              ),
              activeBrokerRepositoryProvider.overrideWith(
                (ref) async => ref.watch(attached) ? broker : null,
              ),
              orderClockProvider.overrideWithValue(() => now),
              accountSnapshotProvider.overrideWith((_) async {
                reads++;
                return _statement(broker);
              }),
              dongpaOperatingCheckpointProvider.overrideWith(
                (_) async => checkpoint,
              ),
              kisConfigProvider.overrideWith((_) async => null),
              kiwoomConfigProvider.overrideWith((_) async => null),
              dongpaStateProvider.overrideWith(
                (_) async => throw const BusinessError('오프라인 확인'),
              ),
              dongpaPriceDataProvider.overrideWith(
                (_) async => throw const BusinessError('오프라인 확인'),
              ),
              sessionPerformanceAutoRecordProvider.overrideWith(
                (_) async => null,
              ),
              paperSettleOnEntryProvider.overrideWith((_) async => 0),
              unknownOrderResolutionProvider.overrideWith((_) async {}),
              legacyOrderReviewProvider.overrideWith((_) async => null),
              brokerObservationProvider.overrideWith((_) async => null),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              theme: AppTheme.dark,
              debugShowCheckedModeBanner: false,
            ),
          ),
        );
        await until(key('account-section-tabs'));
        final c = ProviderScope.containerOf(
          t.element(find.byType(AccountTab)),
          listen: false,
        );
        // Attach only after startup, which has its own automatic reconciliation.
        c.read(attached.notifier).state = true;
        await settle();
        await tap(key('account-section-tab-holdings'));
        await search('holding-search', 'qqq nasd');
        expect(find.text('40.0%'), findsOneWidget);
        expect(find.textContaining('최대 비중 · SOXL'), findsOneWidget);
        expect(key('holding-row-0'), findsNothing);
        await tap(find.text('목록 초기화'));
        await tap(key('holding-sort-valuation'));
        expect(find.text('주문 가능 0주'), findsOneWidget);
        expect(find.text('주문 가능 미제공'), findsOneWidget);
        stage('verified-allocation');
        await tap(key('account-section-tab-reconciliation'));
        await until(find.text('앱에만 있음'));
        expect(find.text('확정 회차 0주 · 전략 외 30주 · 증권사 30주'), findsOneWidget);
        expect(find.text('로컬 2개 · 계좌 1개 · 매칭 1개'), findsOneWidget);
        await tap(find.text('앱에만 있음'));
        await tap(find.text('실행 감사 열기 · qa-QA99'));
        await until(key('qa-QA99'));
        expect(key('qa-QA88'), findsNothing);
        expect(key('qa-FOREIGN'), findsNothing);
        await tap(find.text('전체 주문 보기'));
        await until(key('audit-order-search'));
        expect(key('qa-FOREIGN'), findsNothing);
        expect(key('qa-QA88'), findsOneWidget);
        await search('audit-order-search', 'qa88 amex');
        expect(key('qa-QA99'), findsNothing);
        expect(key('qa-QA88'), findsOneWidget);
        stage('scoped-audit');
        router.go('/account');
        await settle();
        await tap(find.text('미체결·체결 내역 보기'));
        await search('account-pending-search', 'QA88');
        expect(find.textContaining('매수 잔량 합계 4주'), findsOneWidget);
        await search('account-fills-search', 'QQQ NASD');
        expect(find.textContaining('매도 체결 수량 합계 3주'), findsOneWidget);
        await search('account-fills-search', 'F2');
        expect(key('account-fills-row-0'), findsNothing);
        expect(key('account-fills-row-1'), findsOneWidget);
        expect(find.textContaining('매도 체결 수량 합계 2주'), findsOneWidget);
        await reveal(key('account-pending-search'), up: true);
        expect(
          t.widget<TextField>(key('account-pending-search')).controller!.text,
          'QA88',
        );
        stage('history-sums');
        await tap(find.text('이 주문 취소 검토'));
        expect(find.text('주문번호 QA88'), findsOneWidget);
        expect(find.text('취소 제출'), findsOneWidget);
        expect(find.textContaining('제출 직전 잔량을 다시 조회'), findsOneWidget);
        expect(find.textContaining(broker.accountNo), findsNothing);
        now = now.add(const Duration(minutes: 2));
        // Fire the observed deadline without waiting two wall-clock minutes
        // or invoking the shell's independent foreground broker refresh.
        c.invalidate(accountEvidenceFreshProvider(_stamp));
        await settle();
        expect(find.text('취소 제출'), findsNothing);
        expect(find.textContaining('조회 또는 주문 기록이 바뀌었습니다'), findsOneWidget);
        await tap(find.text('닫기'));
        await tap(key('account-section-tab-holdings'));
        expect(find.textContaining('비중 미표시'), findsOneWidget);
        expect(find.textContaining('주문 가능'), findsNothing);
        expect(reads, 1);
        expect(broker.lookups, 0);
        expect(await db.query(CancellationJournal.table), isEmpty);
        expect(await db.query('order_journal', orderBy: 'scope,id'), before);
        expect(
          (await db.rawQuery('PRAGMA integrity_check')).single.values.single,
          'ok',
        );
        stage(
          'expiry-revoked http=0 mutations=0 journal=unchanged integrity=ok',
        );
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump();
        router.dispose();
        await db.close();
        await deleteDatabase(path);
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
