import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/performance/daily_performance.dart';
import 'package:trade_bot/domain/performance/session_performance.dart';
import 'package:trade_bot/presentation/today/session_performance_card.dart';
import 'package:trade_bot/presentation/widgets/performance_evidence.dart';
import 'package:trade_bot/providers/session_provider.dart';

const _record = DailyPerformance(
  date: '2026-11-27',
  priceDate: '2026-11-25',
  phase: PerformancePhase.beforeClose,
  totalAssets: 100,
  cashBalance: 10,
  holdingQty: 2,
  realizedPnlToDate: -4,
  unrealizedPnl: 3,
  drawdownRate: 0,
);

Future<void> _show(
  WidgetTester tester,
  PerformanceResult? Function() read,
) async {
  await tester.binding.setSurfaceSize(const Size(320, 600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionPerformanceAutoRecordProvider.overrideWith((_) async => read()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: const SingleChildScrollView(child: SessionPerformanceCard()),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'legacy evidence remains unknown rather than declaring a closing bar',
    () {
      final old = DailyPerformance.fromJson({
        ..._record.toJson()
          ..remove('priceDate')
          ..remove('phase'),
      });
      expect(performanceEvidenceLabel(old), contains('근거 미기록'));
      expect(performanceEvidenceLabel(old), isNot(contains('마감 후')));
      expect(
        performanceEvidenceLabel(
          _record.copyWith(
            priceDate: _record.date,
            phase: PerformancePhase.afterClose,
          ),
        ),
        contains('마감 후 · 당일 종가'),
      );
    },
  );

  testWidgets(
    'partial success identifies both dates and retries the checkmark',
    (tester) async {
      var runs = 0;
      await _show(
        tester,
        () => ++runs == 1
            ? const PerformanceResult.checklistFailed(_record)
            : const PerformanceResult.saved(_record),
      );
      expect(find.textContaining('기록 저장됨 · 완료 표시 실패'), findsOneWidget);
      expect(find.textContaining('가격 기준일 2026-11-25'), findsOneWidget);
      expect(find.textContaining('미국 계산일 2026-11-27'), findsOneWidget);
      expect(find.textContaining('마감 전 · 직전 거래일 종가'), findsOneWidget);
      final button = find.byKey(const ValueKey('session-performance-retry'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(runs, 2);
      expect(find.text('자동 저장 완료'), findsOneWidget);
      expect(button, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a rejected write is not shown as completed', (tester) async {
    await _show(tester, () => const PerformanceResult.saveFailed());
    expect(find.text('기록 저장 실패'), findsOneWidget);
    expect(find.text('기록 다시 시도'), findsOneWidget);
    expect(find.text('자동 저장 완료'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'retrying a rejected write reads a new clock and runs stage one once',
    (tester) async {
      var ticks = 0;
      var writes = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionNowEtProvider.overrideWith(
              (_) => DateTime.utc(2026, 11, 27, 17, 59, ++ticks),
            ),
            sessionPerformanceWriteProvider.overrideWith((ref) async {
              ref.watch(sessionNowEtProvider);
              return ++writes == 1
                  ? const PerformanceResult.saveFailed()
                  : const PerformanceResult.saved(_record);
            }),
            sessionPerformanceAutoRecordProvider.overrideWith(
              (ref) => ref.watch(sessionPerformanceWriteProvider.future),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SessionPerformanceCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect([ticks, writes], [1, 1]);
      await tester.tap(find.text('기록 다시 시도'));
      await tester.pumpAndSettle();
      expect([ticks, writes], [2, 2]);
      expect(find.text('자동 저장 완료'), findsOneWidget);
      expect(find.text('기록 다시 시도'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final hold in PerformanceHold.values) {
    testWidgets('explicit hold · $hold', (tester) async {
      await _show(tester, () => PerformanceResult.deferred(hold));
      expect(find.text('자동 기록 보류'), findsOneWidget);
      expect(find.textContaining('가격 기준일 2026'), findsNothing);
      expect(find.textContaining('완료 표시 다시'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a changed observation offers a full retry, not a stale mark', (
    tester,
  ) async {
    await _show(
      tester,
      () => const PerformanceResult.deferred(PerformanceHold.sessionChanged),
    );
    expect(find.text('기록 다시 시도'), findsOneWidget);
    expect(find.text('완료 표시 다시 시도'), findsNothing);
  });

  testWidgets('no active trading day does not imply a failed write', (
    tester,
  ) async {
    await _show(tester, () => null);
    expect(
      find.byKey(const ValueKey('today-session-performance')),
      findsNothing,
    );
  });
}
