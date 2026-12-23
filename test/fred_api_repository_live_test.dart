import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/fred/fred_api_repository.dart';

import 'support/live_env.dart';

void main() {
  test(
    'live FRED API returns numeric observations for one macro series',
    () async {
      if (!isFredLiveQaEnabled()) {
        markTestSkipped(
          'Set RUN_FRED_LIVE_QA=true to spend a bounded live FRED request.',
        );
        return;
      }

      final apiKey = await loadFredApiKeyForLiveQa();
      if (apiKey.isEmpty) {
        markTestSkipped(
          'FRED_API_KEY is required via dart-define, environment, or .env.',
        );
        return;
      }

      final repository = FredApiRepository(apiKey: apiKey);
      final series = await repository.getSeriesBatch(const ['T10Y3M']);

      expect(series.keys, contains('T10Y3M'));
      for (final entry in series.entries) {
        expect(entry.value.points, isNotEmpty, reason: entry.key);
        expect(entry.value.latest?.value.isFinite, isTrue, reason: entry.key);
      }
    },
  );
}
