import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/account/account_evidence.dart';
import 'package:trade_bot/domain/account/account_models.dart';

void main() {
  final now = DateTime.utc(2026, 11, 13, 15);
  AccountSnapshot snapshot({
    Duration age = Duration.zero,
    bool cashVerified = true,
    List<String> errors = const [],
    double cash = 20,
    Set<AccountQueryPart>? parts,
  }) => AccountSnapshot(
    environment: 'live',
    fetchedAt: now.subtract(age),
    balance: AccountBalance(
      cashUsd: cash,
      cashUsdVerified: cashVerified,
      totalEvalUsd: 80,
      unrealizedPnlUsd: 0,
      positions: const [],
    ),
    pendingOrders: const [],
    filledOrders: const [],
    errors: errors,
    verifiedParts: parts,
  );
  test('only complete fresh observed capital may be used for planning', () {
    expect(verifiedAccountCapital(snapshot(), now), 100);
    expect(
      verifiedAccountCapital(
        snapshot(age: const Duration(milliseconds: 119999)),
        now,
      ),
      100,
    );
    expect(
      verifiedAccountCapital(snapshot(age: accountPlanningMaxAge), now),
      isNull,
    );
    for (final part in AccountQueryPart.values) {
      final incomplete = snapshot(
        parts: AccountQueryPart.values.toSet()..remove(part),
      );
      expect(
        verifiedAccountCapital(incomplete, now),
        isNull,
        reason: part.name,
      );
    }
    expect(accountEvidenceRemaining(now.toLocal(), now), accountPlanningMaxAge);
    expect(
      verifiedAccountCapital(snapshot(age: const Duration(seconds: 121)), now),
      isNull,
    );
    expect(
      verifiedAccountCapital(snapshot(age: const Duration(seconds: -1)), now),
      isNull,
    );
    expect(verifiedAccountCapital(snapshot(cashVerified: false), now), isNull);
    expect(
      verifiedAccountCapital(snapshot(errors: ['pending failed']), now),
      isNull,
    );
    expect(verifiedAccountCapital(snapshot(cash: double.nan), now), isNull);
    expect(verifiedAccountCapital(snapshot(cash: -1), now), isNull);
    expect(verifiedAccountCapital(null, now), isNull);
  });
}
