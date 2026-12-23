import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/regime/regime_store.dart';
import 'package:trade_bot/domain/regime/regime_models.dart';

import 'support/fake_path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('regime_store_test');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  test('동시 확정 이력 append는 서로 다른 날짜를 모두 보존한다', () async {
    const store = RegimeStore();

    await Future.wait([
      for (var i = 0; i < 10; i++)
        store.appendConfirmed(
          ConfirmedRegimeRecord(
            date: DateTime.utc(2026, 7, 1 + i),
            level: RegimeLevel.neutral,
            bullScore: i.toDouble(),
            bearScore: 0,
          ),
        ),
    ]);

    final history = await store.loadHistory();
    expect(history, hasLength(10));
    expect(
      history.map((entry) => entry.date.day),
      List.generate(10, (i) => i + 1),
    );
  });

  test('동시 감사 append는 모든 레코드를 보존한다', () async {
    const store = RegimeStore();

    await Future.wait([
      for (var i = 0; i < 10; i++)
        store.appendAudit(
          RegimeAuditRecord(
            ts: DateTime.utc(2026, 7, 1, 0, i),
            decisionJson: const {},
            overrideJson: null,
            verdict: 'proposed',
            reason: 'reason-$i',
            appliedBy: 'system',
          ),
        ),
    ]);

    final audit = await store.loadRecent(20);
    expect(audit, hasLength(10));
    expect(audit.map((entry) => entry.reason).toSet(), {
      for (var i = 0; i < 10; i++) 'reason-$i',
    });
  });
}
