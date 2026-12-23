import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/orders/execution_cost_store.dart';
import 'package:trade_bot/presentation/operations/execution_cost_card.dart';
import 'package:trade_bot/providers/execution_cost_provider.dart';
import 'package:trade_bot/providers/broker_provider.dart';

class _Store extends ExecutionCostStore {
  _Store()
    : super(
        database: () async => throw StateError('not used'),
        scope: () async => null,
      );
  bool empty = false, readError = false, saveError = false, partial = false;
  int saves = 0;
  @override
  Future<List<ExecutionCostCandidate>> load() async {
    if (readError) throw const StorageError('읽기 실패');
    if (empty) return [];
    return [
      ExecutionCostCandidate(
        scope: 'test',
        execution: {
          'execution_key': 'key',
          'order_id': 'id',
          'order_no': 'B1',
          'trading_date': '20261002',
          'cumulative_qty': partial ? 6 : 10,
          'cumulative_gross': '300',
          'side': 'buy',
        },
        orderQty: 10,
        currentId: null,
        costs: null,
        historyCount: 0,
      ),
    ];
  }

  @override
  Future<void> save({
    required ExecutionCostCandidate basis,
    required String grossUsd,
    required String commissionUsd,
    required String secUsd,
    required String otherUsd,
    required String evidence,
    required bool confirmed,
  }) async {
    expect(confirmed, isTrue);
    expect(grossUsd, '300');
    expect(commissionUsd, '0.21');
    expect(secUsd, '0');
    expect(otherUsd, '0');
    expect(evidence, '명세 B1');
    if (saveError) throw const BusinessError('체결 증거 변경');
    saves++;
  }
}

void main() {
  testWidgets(
    'stored-only read, explicit costs, confirmation, save error and retry',
    (t) async {
      final store = _Store();
      var brokerReads = 0;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            executionCostStoreProvider.overrideWithValue(store),
            activeBrokerRepositoryProvider.overrideWith((ref) async {
              brokerReads++;
              throw StateError('network forbidden');
            }),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: ExecutionCostCard()),
            ),
          ),
        ),
      );
      expect(find.text('비용 증거 읽는 중…'), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.text('비용 미확인'), findsOneWidget);
      Future<void> submit() async {
        await t.tap(find.text('명세 비용 확인'));
        await t.pumpAndSettle();
        expect(
          t
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, '비용 증거 저장'),
              )
              .onPressed,
          isNull,
        );
        for (var i = 0; i < 5; i++) {
          final field = find.byKey(ValueKey('cost-input-$i'));
          await t.ensureVisible(field);
          await t.enterText(field, ['300', '0.21', '0', '0', '명세 B1'][i]);
        }
        t.testTextInput.hide();
        await t.pumpAndSettle();
        final checkbox = find.byType(Checkbox);
        await t.ensureVisible(checkbox);
        await t.pumpAndSettle();
        await t.tap(checkbox);
        await t.pumpAndSettle();
        await t.tap(find.text('비용 증거 저장'));
        await t.pumpAndSettle();
      }

      store.saveError = true;
      await submit();
      expect(find.text('체결 증거 변경'), findsOneWidget);
      expect(store.saves, 0);
      store.saveError = false;
      await submit();
      expect(store.saves, 1);
      expect(find.textContaining('실제 원장과 주문 권한은 바뀌지'), findsOneWidget);
      store.partial = true;
      await t.tap(find.text('저장된 체결 다시 읽기'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<OutlinedButton>(find.byKey(const ValueKey('cost-edit-key')))
            .onPressed,
        isNull,
      );
      store.readError = true;
      await t.tap(find.text('저장된 체결 다시 읽기'));
      await t.pumpAndSettle();
      expect(find.text('읽기 실패'), findsOneWidget);
      store.readError = false;
      store.empty = true;
      await t.tap(find.text('저장된 체결 다시 읽기'));
      await t.pumpAndSettle();
      expect(find.textContaining('체결 기록이 없습니다'), findsOneWidget);
      expect(brokerReads, 0);
      expect(t.takeException(), isNull);
    },
  );
}
