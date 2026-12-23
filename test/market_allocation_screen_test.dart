import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/market/market_model_client.dart';
import 'package:trade_bot/domain/bigloop/market_evidence.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';
import 'package:trade_bot/domain/orders/order_account_scope.dart';
import 'package:trade_bot/presentation/operations/market_allocation_screen.dart';
import 'package:trade_bot/presentation/theme/app_theme.dart';
import 'package:trade_bot/providers/broker_provider.dart';
import 'package:trade_bot/providers/market_allocation_provider.dart';
import 'support/market_review_fixture.dart';

void main() {
  setUpAll(tz.initializeTimeZones);
  testWidgets('small screen: failed data → retry → review → abstention', (
    t,
  ) async {
    const preview = String.fromEnvironment('MARKET_PREVIEW_DIR');
    const font = String.fromEnvironment('MARKET_PREVIEW_FONT');
    if (font.isNotEmpty) {
      final loader = FontLoader('Preview');
      loader.addFont(
        Future.value(ByteData.sublistView(File(font).readAsBytesSync())),
      );
      await loader.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 820);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final captured = DateTime.utc(2026, 12, 2, 14);
    final policy = MarketPolicy.fromJson(
      jsonDecode(
        await rootBundle.loadString('assets/policy/macro-allocation.json'),
      ),
    );
    final date = '2026-12-01';
    final pack = MarketEvidence(policy, captured, [
      for (final s in policy.symbols)
        MarketFact(
          'price.$s',
          'Yahoo Finance · $s',
          date,
          {
            'return': .012,
            'trendEfficiency': .26,
            'annualVolatility': .4,
            'drawdownFromWindowHigh': -.025,
          },
          marketDigest([s]),
          MarketFactKind.price,
        ),
      MarketFact(
        'vix',
        'Cboe · VIX 종가',
        date,
        {'indexPoints': 22.1},
        marketDigest([22.1]),
        MarketFactKind.macro,
      ),
      MarketFact(
        'sofr',
        '뉴욕 연은 · SOFR',
        date,
        {'ratePercent': 4.0},
        marketDigest([4.0]),
        MarketFactKind.macro,
      ),
      for (final s in policy.sleeves)
        modeledFees(s.feeSchedule!, date, .0007, 0),
    ]);
    final config = MarketModelConnection(
      'https://model.example/v1/chat/completions',
      '모의 분석 예시',
      '',
    );
    var reads = 0, requests = 0;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            requests++;
            final body = {
              ...modelResponse(pack),
              'thesis':
                  '동파와 돌파는 모두 SOXL에 노출됩니다. 최근 추세가 약해 위험 예산의 절반만 쓰는 예시입니다.',
              'invalidation': '동일가중 지수의 추세가 회복되고 변동성이 낮아지면 다시 봅니다.',
              'scores': {
                for (final s in policy.sleeves)
                  s.id: s.id == 'breakout_soxl' ? 0.25 : 0.75,
              },
              if (requests > 1) ...{
                'action': 'abstain',
                'scores': <String, double>{},
                'riskScale': 0,
              },
            };
            h.resolve(
              Response<String>(
                requestOptions: o,
                statusCode: 200,
                data: jsonEncode({
                  'model': '모의 분석 예시',
                  'choices': [
                    {
                      'finish_reason': 'stop',
                      'message': {'content': jsonEncode(body)},
                    },
                  ],
                }),
              ),
            );
          },
        ),
      );
    final boundary = GlobalKey();
    final theme = AppTheme.dark;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          orderClockProvider.overrideWithValue(() => captured),
          orderAccountScopeProvider.overrideWith(
            (ref) async => const OrderAccountScope(
              broker: BrokerId.kis,
              accountId: 'fixture',
              environment: 'mock',
            ),
          ),
          marketModelConnectionProvider.overrideWith((ref) async => config),
          marketModelClientProvider.overrideWithValue(MarketModelClient(dio)),
          marketEvidenceProvider.overrideWith((ref) async {
            if (++reads == 1) throw const BusinessError('공식 자료를 확인할 수 없습니다.');
            return pack;
          }),
        ],
        child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: font.isEmpty
                ? theme
                : theme.copyWith(
                    textTheme: theme.textTheme.apply(fontFamily: 'Preview'),
                    appBarTheme: theme.appBarTheme.copyWith(
                      titleTextStyle: theme.appBarTheme.titleTextStyle
                          ?.copyWith(fontFamily: 'Preview'),
                    ),
                  ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(preview.isEmpty ? 1.55 : 1.10),
              ),
              child: child!,
            ),
            home: const MarketAllocationScreen(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('공식 자료를 확인할 수 없습니다.'), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '시황 분석하기'))
          .onPressed,
      isNull,
    );
    await t.ensureVisible(find.text('자료 다시 받기'));
    await t.tap(find.text('자료 다시 받기'));
    await t.pumpAndSettle();
    Future<void> snap(String name) async {
      if (preview.isEmpty) return;
      final box =
          boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await t.runAsync(() async {
        final frame = await box.toImage(pixelRatio: 2);
        final bytes = await frame.toByteData(format: ui.ImageByteFormat.png);
        await Directory(preview).create(recursive: true);
        await File(
          '$preview/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        frame.dispose();
      });
    }

    await snap('01-evidence');
    await t.scrollUntilVisible(
      find.text('시황 분석하기'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(find.text('시황 분석하기'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.textContaining('50.0% 사용 제안'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('50.0% 사용 제안'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('배분 제안에 담기'),
      230,
      scrollable: find.byType(Scrollable).first,
    );
    await t.drag(find.byType(ListView), const Offset(0, -330));
    await t.pumpAndSettle();
    await snap('02-decision');
    expect(t.takeException(), isNull);
    await t.scrollUntilVisible(
      find.text('시황 분석하기'),
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(find.text('시황 분석하기'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('판단 보류'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('판단 보류'), findsOneWidget);
    expect(find.text('배분 제안에 담기'), findsNothing);
    expect(requests, 2);
    expect(t.takeException(), isNull);
  });
}
