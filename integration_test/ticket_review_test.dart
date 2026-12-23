import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'ticket_flow.dart';

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Ticket QA blocks network requests');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  HttpOverrides.global = _Offline();
  SharedPreferences.setMockInitialValues({});
  testWidgets('compare a saved KST plan at the US open without any transport', (
    t,
  ) async {
    await exerciseTicket(
      t,
      capture: (name) async {
        if (const bool.fromEnvironment('CAPTURE_OPERATING_UX')) {
          debugPrint('DONGPA_UX_FRAME $name');
          await t.runAsync(
            () => Future<void>.delayed(const Duration(seconds: 3)),
          );
        }
      },
    );
  });
}
