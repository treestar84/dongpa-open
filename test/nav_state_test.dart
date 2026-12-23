import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trade_bot/presentation/shell/nav_state.dart';

void main() {
  group('nav section persistence', () {
    test('navSectionOverrides defaults to no overrides when unset', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final overrides = navSectionOverrides(prefs);

      expect(overrides, isEmpty);
    });

    test('navSectionOverrides restores last saved section by enum name', () async {
      SharedPreferences.setMockInitialValues({
        'nav.historySection': 'record',
        'nav.operationsSection': 'audit',
        'nav.accountSection': 'holdings',
      });
      final prefs = await SharedPreferences.getInstance();

      final container = ProviderContainer(
        overrides: navSectionOverrides(prefs),
      );
      addTearDown(container.dispose);

      expect(container.read(historySectionProvider), HistorySection.record);
      expect(
        container.read(operationsSectionProvider),
        OperationsSection.audit,
      );
      expect(container.read(accountSectionProvider), AccountSection.holdings);
    });

    test('navSectionOverrides ignores unknown/corrupt saved names', () async {
      SharedPreferences.setMockInitialValues({
        'nav.historySection': 'not-a-real-section',
      });
      final prefs = await SharedPreferences.getInstance();

      final container = ProviderContainer(
        overrides: navSectionOverrides(prefs),
      );
      addTearDown(container.dispose);

      // 손상된 값은 무시하고 기본값으로 시작한다(크래시 없음).
      expect(container.read(historySectionProvider), HistorySection.overview);
    });

    test(
      'NavSectionPersistenceObserver saves section changes as enum name strings',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        final container = ProviderContainer(
          observers: [NavSectionPersistenceObserver(prefs)],
        );
        addTearDown(container.dispose);

        container.read(operationsSectionProvider.notifier).state =
            OperationsSection.live;
        container.read(accountSectionProvider.notifier).state =
            AccountSection.orders;
        container.read(historySectionProvider.notifier).state =
            HistorySection.pnl;

        expect(prefs.getString('nav.operationsSection'), 'live');
        expect(prefs.getString('nav.accountSection'), 'orders');
        expect(prefs.getString('nav.historySection'), 'pnl');
      },
    );

    test('round trip: save then restore yields the same section', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final writer = ProviderContainer(
        observers: [NavSectionPersistenceObserver(prefs)],
      );
      writer.read(operationsSectionProvider.notifier).state =
          OperationsSection.advanced;
      writer.dispose();

      final reader = ProviderContainer(
        overrides: navSectionOverrides(prefs),
      );
      addTearDown(reader.dispose);

      expect(
        reader.read(operationsSectionProvider),
        OperationsSection.advanced,
      );
    });
  });
}
