import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/breakout/breakout_simulator.dart';
import 'package:trade_bot/domain/breakout/breakout_config.dart';

void main() {
  test(
    'unimplemented dual system must not silently return single-system profit',
    () {
      expect(
        () => simulateBreakout(
          BreakoutConfig.defaultConfig.copyWith(useDualSystem: true),
          [(DateTime(2026, 3, 5), 40.0)],
          DateTime(2026, 3, 5),
        ),
        throwsUnsupportedError,
      );
    },
  );
}
