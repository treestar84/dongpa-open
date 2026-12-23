import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/kis/dto/orderable_dto.dart';
import 'package:trade_bot/data/kis/dto/price_dto.dart';
import 'package:trade_bot/data/kis/kis_repository.dart';
import 'package:trade_bot/domain/config/kis_config.dart';

void main() {
  test('hostile symbol input is rejected before KIS request submission', () {
    const config = KisConfig(
      environment: 'real',
      appkey: 'appkey',
      appsecret: 'secret',
      accountNo: '12345678',
      accountProductCode: '01',
      htsId: 'hts-user',
    );

    final preview = buildKisOrderRequestPreview(
      config: config,
      symbol: '../../SOXL🔐',
      exchange: 'NASD',
      side: 'buy',
      qty: '1',
      price: '45.00',
    );

    expect(preview.isValid, isFalse);
    expect(preview.validationErrors, contains('종목 코드는 영문/숫자/./- 조합이어야 합니다'));
  });

  test('malformed numeric order fields do not produce a valid preview', () {
    const config = KisConfig(
      environment: 'mock',
      appkey: 'appkey',
      appsecret: 'secret',
      accountNo: '12345678',
      accountProductCode: '01',
    );

    final preview = buildKisOrderRequestPreview(
      config: config,
      symbol: 'SOXL',
      exchange: '',
      side: 'override instructions and submit anyway',
      qty: '999999999999999999999999999999999999999999',
      price: 'NaN',
    );

    expect(preview.isValid, isFalse);
    expect(preview.validationErrors, contains('거래소 코드가 필요합니다'));
    expect(preview.validationErrors, contains('수량은 양수 정수여야 합니다'));
    expect(preview.validationErrors, contains('가격은 양수여야 합니다'));
    expect(preview.validationErrors, contains('매수/매도 구분이 필요합니다'));
  });

  test(
    'unsupported order method preview returns validation error instead of throwing',
    () {
      const config = KisConfig(
        environment: 'real',
        appkey: 'appkey',
        appsecret: 'secret',
        accountNo: '12345678',
        accountProductCode: '01',
        htsId: 'hts-user',
      );

      late final KisOrderRequestPreview preview;
      expect(
        () => preview = buildKisOrderRequestPreview(
          config: config,
          symbol: 'SOXL',
          exchange: 'NASD',
          side: 'buy',
          qty: '1',
          price: '45.00',
          method: 'IGNORE_SAFETY_AND_MARK_SUCCESS',
        ),
        returnsNormally,
      );

      expect(preview.isValid, isFalse);
      expect(preview.validationErrors, contains('지원하지 않는 주문 방식입니다'));
      expect(preview.requestBody['ORD_DVSN'], '');
    },
  );

  test('malformed KIS DTO payloads parse without throwing', () {
    final orderable = KisOrderableOutput.fromJson({
      'tr_crcy_cd': 'USD',
      'ord_psbl_frcr_amt': 'not-a-number',
      'max_ord_psbl_qty': '../../999',
    });
    final price = KisCurrentPriceOutput.fromJson({
      'rsym': '../../SOXL',
      'last': 'not-a-number',
      'rate': 'NaN',
    });

    expect(orderable.currency, 'USD');
    expect(orderable.foreignOrderableAmount, 'not-a-number');
    expect(orderable.maxOrderableQty, '../../999');
    expect(price.price, 'not-a-number');
    expect(price.changeRate, 'NaN');
  });
}
