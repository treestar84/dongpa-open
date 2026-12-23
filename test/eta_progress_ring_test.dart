// eta_progress_ring.dart 단위/위젯 테스트. 순수 위젯(progress+elapsed만
// 입력)이라 실제 스윕/백테스트 구동 없이 외삽·억제 로직만 검증한다.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/presentation/widgets/eta_progress_ring.dart';

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
}

void main() {
  testWidgets('progress가 null이면 indeterminate 링만 보이고 ETA 텍스트는 없다', (
    tester,
  ) async {
    await _pump(
      tester,
      const EtaProgressRing(progress: null, elapsed: Duration(seconds: 5)),
    );

    final ring = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(ring.value, isNull);
    expect(find.textContaining('남음'), findsNothing);
  });

  testWidgets('progress가 5% 미만이면 ETA를 숨긴다', (tester) async {
    await _pump(
      tester,
      const EtaProgressRing(progress: 0.02, elapsed: Duration(seconds: 5)),
    );

    expect(find.textContaining('남음'), findsNothing);
  });

  testWidgets('progress가 5% 이상이면 경과/진행률로 외삽한 ETA를 보여준다', (tester) async {
    // elapsed=10s, progress=0.5 → 남은시간 추정 10s.
    await _pump(
      tester,
      const EtaProgressRing(progress: 0.5, elapsed: Duration(seconds: 10)),
    );

    expect(find.text('~10s 남음'), findsOneWidget);
    final ring = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(ring.value, 0.5);
  });

  testWidgets('progress가 100% 이상이면 ETA를 숨긴다(종료)', (tester) async {
    await _pump(
      tester,
      const EtaProgressRing(progress: 1.0, elapsed: Duration(seconds: 10)),
    );

    expect(find.textContaining('남음'), findsNothing);
  });

  testWidgets('직전 관측치보다 진행률이 역행하면 ETA를 숨기고 indeterminate로 전환한다', (
    tester,
  ) async {
    final key = GlobalKey();
    await _pump(
      tester,
      EtaProgressRing(
        key: key,
        progress: 0.6,
        elapsed: const Duration(seconds: 6),
      ),
    );
    expect(find.textContaining('남음'), findsOneWidget);

    // 같은 key로 다시 빌드하면서 진행률이 뒤로 간다(역행) — ETA 텍스트가
    // 사라지고 링이 indeterminate(value=null)로 바뀐다.
    await _pump(
      tester,
      EtaProgressRing(
        key: key,
        progress: 0.3,
        elapsed: const Duration(seconds: 7),
      ),
    );
    expect(find.textContaining('남음'), findsNothing);
    final ring = tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    expect(ring.value, isNull);
  });

  test('formatShortDuration은 1분 미만/이상을 압축 표기한다', () {
    expect(formatShortDuration(const Duration(seconds: 28)), '28s');
    expect(formatShortDuration(const Duration(seconds: 80)), '1m 20s');
  });
}
