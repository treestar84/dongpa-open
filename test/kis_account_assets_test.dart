import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/dto/account_assets_dto.dart';

Map<String, dynamic> assetBody({bool financial = false}) => {
  'output1': List.generate(
    financial ? 17 : 20,
    (i) => <String, dynamic>{'evlu_amt': '${100 + i}'},
  ),
  'output2': {'tot_asst_amt': '1,234,567', 'cma_evlu_amt': '900'},
};

void main() {
  test(
    'normal account maps current 20-category RP/promissory note row; CMA is separate',
    () {
      final a = KisAccountAssets.fromJson(
        assetBody(),
        accountProductCode: '01',
      );
      expect(a.rpAmountKrw, 107);
      expect(a.includesPromissoryNotes, isTrue);
      expect(a.foreignRpAmountKrw, isNull);
      expect(a.cmaAmountKrw, 900);
      expect(a.totalAssetsKrw, 1234567); // Neither RP nor CMA is added again.
    },
  );
  test('financial account maps distinct KRW and foreign RP rows', () {
    final a = KisAccountAssets.fromJson(
      assetBody(financial: true),
      accountProductCode: '21',
    );
    expect(a.rpAmountKrw, 213);
    expect(a.foreignRpAmountKrw, 107);
    expect(a.includesPromissoryNotes, isFalse);
  });
  test(
    'layout drift, incomplete rows and unknown amounts do not become zero RP',
    () {
      for (final modify in <void Function(Map<String, dynamic>)>[
        (b) => (b['output1'] as List).removeLast(),
        (b) => (b['output1'] as List).add({'evlu_amt': '0'}),
        (b) => b['output2'] = null,
        (b) => b['output1'][7]['evlu_amt'] = null,
        (b) => b['output1'][7]['evlu_amt'] = '-1',
        (b) => b['output1'][7]['evlu_amt'] = 'NaN',
      ]) {
        final body = assetBody();
        modify(body);
        expect(
          () => KisAccountAssets.fromJson(body, accountProductCode: '01'),
          throwsA(isA<ParseError>()),
        );
      }
    },
  );
  test('an explicit zero RP is valid, missing CMA is unknown', () {
    final b = assetBody();
    b['output1'][7]['evlu_amt'] = '0';
    b['output2'].remove('cma_evlu_amt');
    final a = KisAccountAssets.fromJson(b, accountProductCode: '01');
    expect(a.rpAmountKrw, 0);
    expect(a.cmaAmountKrw, isNull);
  });
}
