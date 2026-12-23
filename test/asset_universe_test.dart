import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/asset_universe.dart';

void main() {
  test('defenseUniverse는 전략ID·심볼이 유일하다', () {
    final strategyIds = defenseUniverse.map((a) => a.strategyId).toList();
    final symbols = defenseUniverse.map((a) => a.symbol).toList();
    expect(strategyIds.toSet().length, strategyIds.length);
    expect(symbols.toSet().length, symbols.length);
  });

  test('bond_sgov는 기존 운영 루프라 locVerified가 true다', () {
    final sgov = defenseUniverse.firstWhere((a) => a.strategyId == 'bond_sgov');
    expect(sgov.locVerified, isTrue);
    expect(sgov.symbol, 'SGOV');
  });

  test('신규 bond_ief·gold_gld는 M0 실측 전까지 locVerified가 false다', () {
    final ief = defenseUniverse.firstWhere((a) => a.strategyId == 'bond_ief');
    final gld = defenseUniverse.firstWhere((a) => a.strategyId == 'gold_gld');
    expect(ief.locVerified, isFalse);
    expect(ief.symbol, 'IEF');
    expect(gld.locVerified, isFalse);
    expect(gld.symbol, 'GLD');
  });

  test('verifiedDefenseStrategyIds는 locVerified인 것만 포함한다', () {
    expect(verifiedDefenseStrategyIds, {'bond_sgov'});
  });
}
