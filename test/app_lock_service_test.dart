import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/data/auth/app_lock_service.dart';

class _Auth extends Mock implements LocalAuthentication {}

void main() {
  setUpAll(() => registerFallbackValue(const AuthenticationOptions()));
  for (final scenario in [
    'unsupported',
    'support-error',
    'auth-error',
    'cancelled',
    'success',
  ]) {
    test(
      'authentication requires explicit device success: $scenario',
      () async {
        final auth = _Auth();
        when(() => auth.isDeviceSupported()).thenAnswer((_) async {
          if (scenario == 'support-error') {
            throw PlatformException(code: 'unavailable');
          }
          return scenario != 'unsupported';
        });
        when(
          () => auth.authenticate(
            localizedReason: any(named: 'localizedReason'),
            options: any(named: 'options'),
          ),
        ).thenAnswer((_) async {
          if (scenario == 'auth-error') {
            throw PlatformException(code: 'no_fragment_activity');
          }
          return scenario == 'success';
        });
        expect(
          await AppLockService(auth).authenticate(reason: 'test'),
          scenario == 'success',
        );
      },
    );
  }
}
