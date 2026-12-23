import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/repositories/broker_selection_store.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/config/kis_config.dart';
import 'package:trade_bot/domain/config/kiwoom_config.dart';
import 'package:trade_bot/presentation/shell/app_drawer.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/kis_provider.dart';
import 'package:trade_bot/providers/kiwoom_provider.dart';

class _FakeBrokerSelectionStore implements BrokerSelectionStore {
  BrokerId? saved;

  @override
  Future<BrokerId?> load() async => null;

  @override
  Future<void> save(BrokerId brokerId) async {
    saved = brokerId;
  }
}

void main() {
  Future<void> pumpDrawer(
    WidgetTester tester, {
    required List<Override> overrides,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: const MaterialApp(
          home: Scaffold(body: Drawer(child: AppDrawer(currentIndex: 0))),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows both brokers with configured/unconfigured badges', (
    tester,
  ) async {
    final store = _FakeBrokerSelectionStore();
    await pumpDrawer(
      tester,
      overrides: [
        brokerSelectionStoreProvider.overrideWithValue(store),
        kisConfigProvider.overrideWith(
          (ref) async => const KisConfig(
            environment: 'mock',
            appkey: 'appkey',
            appsecret: 'secret',
            accountNo: '12345678',
            accountProductCode: '01',
          ),
        ),
        kiwoomConfigProvider.overrideWith((ref) async => null),
      ],
    );

    expect(find.text('한국투자증권'), findsOneWidget);
    expect(find.text('키움증권'), findsOneWidget);
    expect(find.text('모의'), findsOneWidget);
    expect(find.text('미설정'), findsOneWidget);
    // KIS is the default selection and is configured, so no hint banner.
    expect(find.textContaining('설정 탭에서 API 키를 등록하세요'), findsNothing);
  });

  testWidgets('tapping an unconfigured broker switches selection and shows hint', (
    tester,
  ) async {
    final store = _FakeBrokerSelectionStore();
    await pumpDrawer(
      tester,
      overrides: [
        brokerSelectionStoreProvider.overrideWithValue(store),
        kisConfigProvider.overrideWith(
          (ref) async => const KisConfig(
            environment: 'mock',
            appkey: 'appkey',
            appsecret: 'secret',
            accountNo: '12345678',
            accountProductCode: '01',
          ),
        ),
        kiwoomConfigProvider.overrideWith((ref) async => null),
      ],
    );

    await tester.tap(find.text('키움증권'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('키움증권: 설정 탭에서 API 키를 등록하세요'),
      findsOneWidget,
    );
    expect(store.saved, BrokerId.kiwoom);
  });

  testWidgets('switching to a configured broker clears the hint banner', (
    tester,
  ) async {
    final store = _FakeBrokerSelectionStore();
    await pumpDrawer(
      tester,
      overrides: [
        brokerSelectionStoreProvider.overrideWithValue(store),
        kisConfigProvider.overrideWith(
          (ref) async => const KisConfig(
            environment: 'mock',
            appkey: 'appkey',
            appsecret: 'secret',
            accountNo: '12345678',
            accountProductCode: '01',
          ),
        ),
        kiwoomConfigProvider.overrideWith(
          (ref) async => const KiwoomConfig(
            environment: 'real',
            appkey: 'appkey',
            secretkey: 'secretkey',
            accountNo: '87654321',
          ),
        ),
      ],
    );

    await tester.tap(find.text('키움증권'));
    await tester.pumpAndSettle();

    expect(find.textContaining('설정 탭에서 API 키를 등록하세요'), findsNothing);
    expect(find.text('실전'), findsOneWidget);
    expect(store.saved, BrokerId.kiwoom);
  });
}
