import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/repositories/dongpa_v2_config_repository.dart';
import 'package:trade_bot/domain/dongpa_v2/dongpa_v2_config.dart';

void main() {
  test('V2 storage is separate and cash adjustments are append-only', () async {
    final directory = await Directory.systemTemp.createTemp('dongpa-v2-test-');
    addTearDown(() => directory.delete(recursive: true));
    final v1File = File('${directory.path}/dongpa_config.json');
    await v1File.writeAsString('v1-sentinel');
    final v2Path = '${directory.path}/dongpa_v2_config.json';
    final repository = DongpaV2ConfigRepository(
      pathResolver: () async => v2Path,
    );

    await repository.save(DongpaV2Settings.standardDefault);
    final adjusted = await repository.appendAdjustment(
      DongpaV2CashAdjustment(
        id: 'seed-20250102',
        date: DateTime(2025, 1, 2),
        type: DongpaV2AdjustmentType.seedIncrease,
        amount: 1000,
        createdAt: DateTime.utc(2025, 1, 2),
      ),
    );

    expect(await v1File.readAsString(), 'v1-sentinel');
    expect(File(v2Path).existsSync(), isTrue);
    expect((await repository.load())!.adjustments, hasLength(1));
    expect(adjusted.adjustments.single.id, 'seed-20250102');

    final original = adjusted.adjustments.single;
    final mutated = DongpaV2CashAdjustment(
      id: original.id,
      date: original.date,
      type: original.type,
      amount: 1001,
      createdAt: original.createdAt,
      note: original.note,
    );
    await expectLater(
      repository.save(
        DongpaV2Settings(
          startDate: adjusted.startDate,
          initialCapital: adjusted.initialCapital,
          periods: adjusted.periods,
          adjustments: [mutated],
          sellTargetPolicy: adjusted.sellTargetPolicy,
          executionPolicy: adjusted.executionPolicy,
          schemaVersion: adjusted.schemaVersion,
        ),
      ),
      throwsStateError,
    );
    await expectLater(
      repository.save(DongpaV2Settings.standardDefault),
      throwsStateError,
    );
  });

  test('concurrent adjustment appends do not lose either audit row', () async {
    final directory = await Directory.systemTemp.createTemp(
      'dongpa-v2-concurrent-test-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final repository = DongpaV2ConfigRepository(
      pathResolver: () async => '${directory.path}/dongpa_v2_config.json',
    );
    await repository.save(DongpaV2Settings.standardDefault);

    await Future.wait([
      repository.appendAdjustment(
        DongpaV2CashAdjustment(
          id: 'concurrent-a',
          date: DateTime(2025, 1, 2),
          type: DongpaV2AdjustmentType.seedIncrease,
          amount: 100,
          createdAt: DateTime.utc(2025, 1, 2),
        ),
      ),
      repository.appendAdjustment(
        DongpaV2CashAdjustment(
          id: 'concurrent-b',
          date: DateTime(2025, 1, 3),
          type: DongpaV2AdjustmentType.manualWithdrawal,
          amount: 50,
          createdAt: DateTime.utc(2025, 1, 3),
        ),
      ),
    ]);

    final ids = (await repository.load())!.adjustments
        .map((item) => item.id)
        .toSet();
    expect(ids, {'concurrent-a', 'concurrent-b'});
  });

  test(
    'a corrupt V2 file is quarantined and never replaced by defaults',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'dongpa-v2-corrupt-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/dongpa_v2_config.json';
      await File(path).writeAsString('{broken-json');
      final repository = DongpaV2ConfigRepository(
        pathResolver: () async => path,
      );

      await expectLater(repository.load(), throwsStateError);
      expect(File(path).existsSync(), isFalse);
      expect(File('$path.corrupt').existsSync(), isTrue);
      await expectLater(repository.load(), throwsStateError);
    },
  );
}
