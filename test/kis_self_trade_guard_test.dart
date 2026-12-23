// 자전가드(ADR-0008) — 설정 모델·저장·판정 순수 함수 테스트(사양서 §6-4).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:trade_bot/data/persistence/paths.dart';
import 'package:trade_bot/data/strategy/strategy_settings_store.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';
import 'package:trade_bot/domain/dongpa/dongpa_types.dart';
import 'package:trade_bot/domain/strategy/kis_self_trade_guard.dart';

import 'support/fake_path_provider.dart';

DongpaOrderLine _line(
  String orderType,
  String sourceDate, {
  double price = 40,
  int qty = 2,
}) => DongpaOrderLine(
  orderType: orderType,
  price: price,
  qty: qty,
  sourceDate: sourceDate,
);

/// 동파 라인을 코디네이터에 실제로 태워(재구현 금지 — 소비만) 판정을 얻는다.
CoordinationResult _coordinate(List<DongpaOrderLine> lines) =>
    coordinateOrderLines(
      lines: [
        for (final l in lines)
          CoordinatorLine(
            strategyId: 'dongpa_soxl',
            symbol: 'SOXL',
            side: l.orderType.startsWith('BUY')
                ? CoordinatorSide.buy
                : CoordinatorSide.sell,
            price: l.price,
            qty: l.qty,
            method: l.orderType.endsWith('MOC') ? 'MOC' : 'LOC',
            sourceRef: l.sourceDate,
          ),
      ],
      availableCashUsd: 100000,
    );

const _allOn = KisSelfTradeGuardSettings(
  enabled: true,
  conflictResolutionEnabled: true,
  autoApplyEnabled: true,
  missedActionAdjustEnabled: true,
);

void main() {
  group('KisSelfTradeGuardSettings', () {
    test('기본값은 전부 OFF다', () {
      const s = KisSelfTradeGuardSettings.defaults;
      expect(s.enabled, isFalse);
      expect(s.conflictResolutionEnabled, isFalse);
      expect(s.autoApplyEnabled, isFalse);
      expect(s.missedActionAdjustEnabled, isFalse);
      expect(s.conflictResolutionActive, isFalse);
      expect(s.autoApplyActive, isFalse);
      expect(s.missedActionAdjustActive, isFalse);
    });

    test('마스터가 꺼져 있으면 하위 3개는 전부 무효다', () {
      const s = KisSelfTradeGuardSettings(
        enabled: false,
        conflictResolutionEnabled: true,
        autoApplyEnabled: true,
        missedActionAdjustEnabled: true,
      );
      expect(s.conflictResolutionActive, isFalse);
      expect(s.autoApplyActive, isFalse);
      expect(s.missedActionAdjustActive, isFalse);
    });

    test('JSON 왕복이 모든 필드를 보존한다', () {
      final restored = KisSelfTradeGuardSettings.fromJson(_allOn.toJson());
      expect(restored.enabled, isTrue);
      expect(restored.conflictResolutionEnabled, isTrue);
      expect(restored.autoApplyEnabled, isTrue);
      expect(restored.missedActionAdjustEnabled, isTrue);
    });

    test('손상 JSON 필드는 OFF로 fail-closed된다', () {
      final restored = KisSelfTradeGuardSettings.fromJson({
        'enabled': 'yes',
        'conflict_resolution_enabled': 1,
        'auto_apply_enabled': null,
        // missed_action_adjust_enabled 누락
      });
      expect(restored.enabled, isFalse);
      expect(restored.conflictResolutionEnabled, isFalse);
      expect(restored.autoApplyEnabled, isFalse);
      expect(restored.missedActionAdjustEnabled, isFalse);
    });
  });

  group('evaluateSelfTradeGuard', () {
    final conflictLines = [
      _line('SELL_LOC', '2026-07-30'),
      _line('BUY_LOC', '2026-08-04'),
    ];

    test('guard off면 inactive — 라인 그대로 통과', () {
      final decision = evaluateSelfTradeGuard(
        settings: KisSelfTradeGuardSettings.defaults,
        coordination: _coordinate(conflictLines),
        lines: conflictLines,
        strategyId: 'dongpa_soxl',
        todayDate: '2026-08-04',
      );
      expect(decision.status, KisSelfTradeGuardStatus.inactive);
      expect(decision.submitLines, conflictLines);
      expect(decision.skippedBuyLines, isEmpty);
      expect(decision.shouldRecordBuySkipped, isFalse);
    });

    test('마스터 on이어도 자전해소 토글이 꺼져 있으면 inactive', () {
      final decision = evaluateSelfTradeGuard(
        settings: const KisSelfTradeGuardSettings(enabled: true),
        coordination: _coordinate(conflictLines),
        lines: conflictLines,
        strategyId: 'dongpa_soxl',
        todayDate: '2026-08-04',
      );
      expect(decision.status, KisSelfTradeGuardStatus.inactive);
    });

    test('coordination null이면 inactive(fail-open — 기존 gate와 동일 원칙)', () {
      final decision = evaluateSelfTradeGuard(
        settings: _allOn,
        coordination: null,
        lines: conflictLines,
        strategyId: 'dongpa_soxl',
        todayDate: '2026-08-04',
      );
      expect(decision.status, KisSelfTradeGuardStatus.inactive);
      expect(decision.submitLines, conflictLines);
    });

    test('매수만 있으면 noConflict', () {
      final lines = [_line('BUY_LOC', '2026-08-04')];
      final decision = evaluateSelfTradeGuard(
        settings: _allOn,
        coordination: _coordinate(lines),
        lines: lines,
        strategyId: 'dongpa_soxl',
        todayDate: '2026-08-04',
      );
      expect(decision.status, KisSelfTradeGuardStatus.noConflict);
      expect(decision.submitLines, lines);
    });

    test('충돌 해소 — 매도 유지·매수 당일 스킵·기록 플래그', () {
      final decision = evaluateSelfTradeGuard(
        settings: _allOn,
        coordination: _coordinate(conflictLines),
        lines: conflictLines,
        strategyId: 'dongpa_soxl',
        todayDate: '2026-08-04',
      );
      expect(decision.status, KisSelfTradeGuardStatus.resolved);
      expect(decision.submitLines, [conflictLines[0]]);
      expect(decision.skippedBuyLines, [conflictLines[1]]);
      expect(decision.isSkippedBuy(conflictLines[1]), isTrue);
      expect(decision.isSkippedBuy(conflictLines[0]), isFalse);
      expect(decision.reason, contains('자전가드'));
      expect(decision.shouldRecordBuySkipped, isTrue);
      expect(decision.todayDate, '2026-08-04');
    });

    test('누락보정 토글이 꺼져 있으면 해소는 하되 기록 플래그는 false', () {
      final decision = evaluateSelfTradeGuard(
        settings: const KisSelfTradeGuardSettings(
          enabled: true,
          conflictResolutionEnabled: true,
        ),
        coordination: _coordinate(conflictLines),
        lines: conflictLines,
        strategyId: 'dongpa_soxl',
        todayDate: '2026-08-04',
      );
      expect(decision.status, KisSelfTradeGuardStatus.resolved);
      expect(decision.shouldRecordBuySkipped, isFalse);
    });

    test('다른 전략의 억제 판정은 소비하지 않는다 — noConflict', () {
      // 코디네이터 판정에 dongpa_soxl 억제가 없으면(다른 전략만 충돌)
      // 동파 라인은 건드리지 않는다.
      final otherStrategyCoordination = coordinateOrderLines(
        lines: const [
          CoordinatorLine(
            strategyId: 'breakout_soxl',
            symbol: 'SOXL',
            side: CoordinatorSide.sell,
            price: 40,
            qty: 1,
            method: 'MOC',
            sourceRef: '2026-08-04',
          ),
          CoordinatorLine(
            strategyId: 'breakout_soxl',
            symbol: 'SOXL',
            side: CoordinatorSide.buy,
            price: 41,
            qty: 1,
            method: 'MOC',
            sourceRef: '2026-08-04',
          ),
        ],
        availableCashUsd: 100000,
      );
      final decision = evaluateSelfTradeGuard(
        settings: _allOn,
        coordination: otherStrategyCoordination,
        lines: conflictLines,
        strategyId: 'dongpa_soxl',
        todayDate: '2026-08-04',
      );
      expect(decision.status, KisSelfTradeGuardStatus.noConflict);
      expect(decision.submitLines, conflictLines);
    });
  });

  group('StrategySettingsStore.loadKisSelfTradeGuard/saveKisSelfTradeGuard', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('kis_self_trade_guard');
      PathProviderPlatform.instance = FakePathProviderPlatform(tempDir);
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('파일이 없으면 기본값(전부 OFF)이다', () async {
      const store = StrategySettingsStore();
      final loaded = await store.loadKisSelfTradeGuard();
      expect(loaded.enabled, isFalse);
      expect(loaded.missedActionAdjustEnabled, isFalse);
    });

    test('저장·로드 왕복', () async {
      const store = StrategySettingsStore();
      await store.saveKisSelfTradeGuard(_allOn);
      final loaded = await store.loadKisSelfTradeGuard();
      expect(loaded.enabled, isTrue);
      expect(loaded.conflictResolutionEnabled, isTrue);
      expect(loaded.autoApplyEnabled, isTrue);
      expect(loaded.missedActionAdjustEnabled, isTrue);
    });

    test('손상 JSON 파일은 기본값(전부 OFF)으로 fail-closed된다', () async {
      final path = await AppPaths.kisSelfTradeGuardFile();
      File(path).writeAsStringSync('{corrupt!!');
      const store = StrategySettingsStore();
      final loaded = await store.loadKisSelfTradeGuard();
      expect(loaded.enabled, isFalse);
      expect(loaded.conflictResolutionEnabled, isFalse);
      expect(loaded.autoApplyEnabled, isFalse);
      expect(loaded.missedActionAdjustEnabled, isFalse);
    });

    test('브로커 스코프 분리 — kiwoom 설정은 KIS와 파일이 다르다', () async {
      const kis = StrategySettingsStore(brokerScope: 'kis');
      await kis.saveKisSelfTradeGuard(_allOn);

      const kiwoom = StrategySettingsStore(brokerScope: 'kiwoom');
      final kiwoomLoaded = await kiwoom.loadKisSelfTradeGuard();
      expect(kiwoomLoaded.enabled, isFalse);

      expect(
        File(p.join(tempDir.path, 'kis_self_trade_guard.json')).existsSync(),
        isTrue,
      );
      await kiwoom.saveKisSelfTradeGuard(
        _allOn.copyWith(autoApplyEnabled: false),
      );
      expect(
        File(
          p.join(tempDir.path, 'kis_self_trade_guard_kiwoom.json'),
        ).existsSync(),
        isTrue,
      );
      expect((await kis.loadKisSelfTradeGuard()).autoApplyEnabled, isTrue);
      expect(
        (await kiwoom.loadKisSelfTradeGuard()).autoApplyEnabled,
        isFalse,
      );
    });
  });
}
