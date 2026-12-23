import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/live_env.dart';

void main() {
  test(
    'FRED live QA stays opt-in even when a key exists in the environment',
    () {
      expect(
        isFredLiveQaEnabled(environment: const {'FRED_API_KEY': 'secret'}),
        isFalse,
      );
      expect(
        isFredLiveQaEnabled(
          environment: const {
            'FRED_API_KEY': 'secret',
            'RUN_FRED_LIVE_QA': 'true',
          },
        ),
        isTrue,
      );
    },
  );

  test('parseDotEnv reads quoted FRED keys without exposing the value', () {
    final entries = parseDotEnv('''
# local secrets
fred_api_key = "abc=123"
IGNORED
FRED_API_KEY='override'
''');

    expect(entries['fred_api_key'], 'abc=123');
    expect(entries['FRED_API_KEY'], 'override');
  });

  test('loadFredApiKeyForLiveQa can read a temporary env file', () async {
    final tempDir = await Directory.systemTemp.createTemp('fred-env-test-');
    addTearDown(() => tempDir.delete(recursive: true));
    final envFile = File('${tempDir.path}/.env')
      ..writeAsStringSync('fred_api_key=test-fred-key\n');

    expect(await loadFredApiKeyForLiveQa(envFile: envFile), 'test-fred-key');
  });
}
