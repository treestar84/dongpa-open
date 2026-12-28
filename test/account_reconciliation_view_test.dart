import 'support/account_scope_fixture.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/account/account_reconciliation.dart';
import 'package:trade_bot/providers/account_reconciliation_provider.dart';

import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/providers/dongpa_operating_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/orders_provider.dart';

void main() {
  AccountSnapshot snapshot(
    String environment, {
    Set<AccountQueryPart>? parts,
  }) => AccountSnapshot(
    environment: environment,
    scopeKey: environment == "real" ? liveScope.key : mockScope.key,
    fetchedAt: DateTime.utc(2026, 11, 13),
    balance: const AccountBalance(
      cashUsd: 100,
      totalEvalUsd: 0,
      unrealizedPnlUsd: 0,
      positions: [],
    ),
    pendingOrders: const [],
    filledOrders: const [],
    verifiedParts: parts,
  );

  test(
    'an offscreen history list does not cause a reconciliation read loop',
    () async {
      var checkpoints = 0, orderReads = 0;
      final c = ProviderContainer(
        overrides: [
          ...accountIdentityFixture(
            clock: () => DateTime.utc(2026, 11, 13),
            scope: liveScope,
          ),
          accountSnapshotProvider.overrideWith((_) async => snapshot('real')),
          dongpaOperatingCheckpointProvider.overrideWith((_) async {
            checkpoints++;
            return null;
          }),
          trackedOrdersProvider.overrideWith((_) async {
            orderReads++;
            return [];
          }),
        ],
      );
      addTearDown(c.dispose);
      final listen = c.listen(
        dongpaAccountReconciliationViewProvider,
        (_, _) {},
      );
      addTearDown(listen.close);
      for (var i = 0; i < 8; i++) {
        await c.pump();
      }
      expect([checkpoints, orderReads], [1, 1]);
      c.invalidate(trackedOrdersProvider);
      for (var i = 0; i < 6; i++) {
        await c.pump();
      }
      expect([checkpoints, orderReads], [1, 2]);
      c.invalidate(dongpaOperatingCheckpointProvider);
      for (var i = 0; i < 6; i++) {
        await c.pump();
      }
      expect([checkpoints, orderReads], [2, 2]);
      expect(c.read(dongpaAccountReconciliationProvider).hasError, isFalse);
    },
  );
  test(
    'mock, partial and disconnected snapshots do not query the live journal',
    () async {
      for (final account in [
        null,
        snapshot('mock'),
        snapshot('real', parts: {AccountQueryPart.pending}),
      ]) {
        var reads = 0;
        final c = ProviderContainer(
          overrides: [
            ...accountIdentityFixture(
              clock: () => DateTime.utc(2026, 11, 13),
              scope: liveScope,
            ),
            accountSnapshotProvider.overrideWith((_) async => account),
            dongpaOperatingCheckpointProvider.overrideWith((_) async {
              reads++;
              return null;
            }),
            trackedOrdersProvider.overrideWith((_) async {
              reads++;
              return [];
            }),
          ],
        );
        final listen = c.listen(
          dongpaAccountReconciliationViewProvider,
          (_, _) {},
        );
        for (var i = 0; i < 5; i++) {
          await c.pump();
        }
        expect(c.read(dongpaAccountReconciliationViewProvider), isNull);
        expect(reads, 0);
        listen.close();
        c.dispose();
      }
    },
  );
  const mismatch = DongpaAccountReconciliation(
    localHoldingQty: 38,
    accountHoldingQty: 0,
    holdingQtyDiff: -38,
    localOrderCount: 3,
    accountPendingOrderCount: 0,
    matchedOrderCount: 0,
    pendingOrderDiff: -3,
    assetDiff: 0,
  );
  for (final fail in [false, true]) {
    test(
      'old account comparison is hidden during refresh and ${fail ? 'error' : 'unconfirmed basis'}',
      () async {
        var requests = 0;
        final next = Completer<DongpaAccountReconciliation?>();
        final c = ProviderContainer(
          overrides: [
            dongpaAccountReconciliationProvider.overrideWith((ref) {
              requests++;
              return requests == 1 ? Future.value(mismatch) : next.future;
            }),
          ],
        );
        addTearDown(c.dispose);
        final subscription = c.listen(
          dongpaAccountReconciliationViewProvider,
          (_, _) {},
        );
        addTearDown(subscription.close);
        await c.read(dongpaAccountReconciliationProvider.future);
        expect(c.read(dongpaAccountReconciliationViewProvider), same(mismatch));
        c.invalidate(dongpaAccountReconciliationProvider);
        expect(c.read(dongpaAccountReconciliationProvider).isLoading, isTrue);
        expect(c.read(dongpaAccountReconciliationViewProvider), isNull);
        final future = c.read(dongpaAccountReconciliationProvider.future);
        if (fail) {
          final failure = expectLater(future, throwsStateError);
          next.completeError(StateError('account unavailable'));
          await failure;
        } else {
          next.complete(null);
          await future;
        }
        expect(c.read(dongpaAccountReconciliationViewProvider), isNull);
      },
    );
  }
}
