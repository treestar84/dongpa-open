import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/dongpa/dongpa_operating_store.dart';
import 'package:trade_bot/presentation/operations/usd_movement_dialog.dart';

void main() {
  Future<void> show(
    WidgetTester t,
    void Function(UsdMovementAttestation?) result,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result(
                await showDialog<UsdMovementAttestation>(
                  context: context,
                  builder: (_) => UsdMovementDialog(
                    fromAt: DateTime.utc(2026, 10, 5, 20),
                    throughAt: DateTime.utc(2026, 10, 6, 1),
                    cashUsd: 13300,
                  ),
                ),
              ),
              child: const Text('명세 열기'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('명세 열기'));
    await t.pumpAndSettle();
  }

  Future<void> enter(WidgetTester t, String label, String value) async {
    final field = find.widgetWithText(TextField, label);
    await t.ensureVisible(field);
    await t.enterText(field, value);
    await t.pump();
  }

  testWidgets(
    'statement entry requires consent and preserves explicit USD amounts and KST posting',
    (t) async {
      UsdMovementAttestation? result;
      await show(t, (v) => result = v);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '명세 증거 기록'))
            .onPressed,
        isNull,
      );
      await enter(t, '명세의 고유 거래 ID (계좌번호 제외)', 'RP-1');
      await enter(t, '게시 시각 (한국시각)', '2026-10-06 09:00:00');
      await enter(t, '실제 원금 (USD)', '100');
      await enter(t, '이자 (USD, 없으면 0)', '0.5');
      await enter(t, '원천징수 세금 (USD, 없으면 0)', '0.1');
      await enter(t, '확인한 명세 이름·메모 (계좌정보 제외)', 'posted USD statement');
      await t.ensureVisible(find.byType(CheckboxListTile));
      await t.tap(find.byType(CheckboxListTile));
      await t.pump();
      await t.tap(find.text('명세 증거 기록'));
      await t.pumpAndSettle();
      expect(result!.rows.single.postedAt, DateTime.utc(2026, 10, 6));
      expect(result!.rows.single.owner, UsdMovementOwner.outside);
      expect(result!.rows.single.principalUsd, '100');
      expect(result!.rows.single.taxUsd, '0.1');
    },
  );
  testWidgets('invalid or out-of-period posting never returns a statement', (
    t,
  ) async {
    UsdMovementAttestation? result;
    await show(t, (v) => result = v);
    await enter(t, '명세의 고유 거래 ID (계좌번호 제외)', 'RP-1');
    await enter(t, '게시 시각 (한국시각)', '2026-02-31 09:00:00');
    await enter(t, '실제 원금 (USD)', '100');
    await enter(t, '확인한 명세 이름·메모 (계좌정보 제외)', 'statement');
    await t.ensureVisible(find.byType(CheckboxListTile));
    await t.tap(find.byType(CheckboxListTile));
    await t.pump();
    await t.tap(find.text('명세 증거 기록'));
    await t.pumpAndSettle();
    expect(result, isNull);
    expect(
      find.text('거래 ID·USD 금액·게시 시각·소유권·전체 기간 확인을 점검하세요.'),
      findsOneWidget,
    );
  });
}
