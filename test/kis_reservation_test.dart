import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/core/error.dart';
import 'package:trade_bot/data/kis/dto/reservation_dto.dart';
import 'package:trade_bot/domain/account/account_models.dart';
import 'package:trade_bot/domain/orders/broker_reservation.dart';

Map<String, dynamic> row({String receipt = '91', String actual = '101'}) => {
  'rsvn_ord_rcit_dt': '20261012',
  'ovrs_rsvn_odno': receipt,
  'ord_dt': actual.isEmpty ? '' : '20261012',
  'ord_gno_brno': actual.isEmpty ? '' : '001',
  'odno': actual,
  'pdno': 'SOXL',
  'ovrs_excg_cd': 'AMEX',
  'sll_buy_dvsn_cd': '02',
  'ft_ord_qty': '3',
  'ft_ord_unpr3': '35.50',
  'ft_ccld_qty': '2',
  'cncl_yn': 'N',
  'ovrs_rsvn_ord_stat_cd': 'unverified-code',
  'ovrs_rsvn_ord_stat_cd_name': '미확인 상태',
  'ord_fwdg_tmd': '223000',
};
FilledOrder fill({
  String no = '101',
  String date = '20261012',
  String qty = '3',
}) => FilledOrder(
  orderNo: no,
  tradingDate: date,
  symbol: 'SOXL',
  exchange: 'AMEX',
  side: 'buy',
  ordQty: qty,
  filledQty: '2',
  filledPrice: 35,
  orderTime: '223000',
);

void main() {
  test(
    'receipt is distinct from actual order and unknown status is preserved',
    () {
      final r = KisReservationDto.fromJson(row());
      expect(r.receiptNo, '91');
      expect(r.actualOrderNo, '101');
      expect(r.statusCode, 'unverified-code');
      expect(BrokerReservation.fromJson(r.toJson()).toJson(), r.toJson());
      expect(
        matchReservation(r, fills: [fill()], pending: []).kind,
        ReservationMatchKind.observed,
      );
    },
  );
  test('never matches receipt number, wrong day or wrong quantity', () {
    final r = KisReservationDto.fromJson(row());
    for (final f in [fill(no: '91'), fill(date: '20261013'), fill(qty: '4')]) {
      expect(
        matchReservation(r, fills: [f], pending: []).kind,
        ReservationMatchKind.unresolved,
      );
    }
    expect(
      matchReservation(r, fills: [fill(), fill()], pending: []).kind,
      ReservationMatchKind.conflict,
    );
  });
  test(
    'receipt without actual order is unresolved; disappearance cannot prove expiry',
    () {
      final r = KisReservationDto.fromJson({
        ...row(actual: ''),
        'ft_ccld_qty': '0',
        'ord_fwdg_tmd': '',
      });
      expect(
        matchReservation(r, fills: [], pending: []).kind,
        ReservationMatchKind.unresolved,
      );
      expect(
        () => requireReservationContinuity([r], []),
        throwsA(isA<BusinessError>()),
      );
    },
  );
  test(
    'numeric omissions, fractions, impossible dates and inconsistent fills fail closed',
    () {
      for (final patch in <Map<String, dynamic>>[
        {'ft_ord_qty': null},
        {'ft_ord_qty': '3.5'},
        {'ft_ord_unpr3': 'NaN'},
        {'ft_ccld_qty': '4'},
        {'rsvn_ord_rcit_dt': '20260230'},
        {'sll_buy_dvsn_cd': ''},
        {'ord_dt': ''},
        {'ord_gno_brno': ''},
        {'cncl_yn': '?'},
      ]) {
        expect(
          () => KisReservationDto.fromJson({...row(), ...patch}),
          throwsA(isA<ParseError>()),
        );
      }
    },
  );
  test('cancellation is separate from actual-order termination', () {
    final before = KisReservationDto.fromJson({
      ...row(actual: ''),
      'ft_ccld_qty': '0',
      'cncl_yn': 'Y',
      'ord_fwdg_tmd': '',
    });
    final after = KisReservationDto.fromJson({...row(), 'cncl_yn': 'Y'});
    expect(
      matchReservation(before, fills: [], pending: []).kind,
      ReservationMatchKind.cancelledBeforeForwarding,
    );
    expect(
      matchReservation(after, fills: [], pending: []).kind,
      ReservationMatchKind.unresolved,
    );
    final attempted = BrokerReservation.fromJson({
      ...before.toJson(),
      'forwardedTime': '223000',
    });
    expect(attempted.cancelledBeforeForwarding, false);
    expect(
      matchReservation(attempted, fills: [], pending: []).kind,
      ReservationMatchKind.unresolved,
    );
  });
}
