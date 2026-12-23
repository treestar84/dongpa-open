import '../../../core/error.dart';

class KisOrderRequest {
  KisOrderRequest({
    required this.cano,
    required this.acntPrdtCd,
    required this.ovrsExcgCd,
    required this.pdno,
    required this.ordQty,
    required this.ovrsOrdUnpr,
    required this.sllType,
    required this.ordDvsn,
    this.ctacTlno = '',
    this.mgcoAptmOdno = '',
    this.ordSvrDvsnCd = '0',
  });

  final String cano; // 계좌번호
  final String acntPrdtCd; // 계좌상품코드
  final String ovrsExcgCd; // 거래소코드
  final String pdno; // 종목코드
  final String ordQty; // 주문수량
  final String ovrsOrdUnpr; // 주문단가
  final String sllType; // 매도유형: 매수는 공란, 매도는 00
  final String ordDvsn; // 주문구분 (00=지정가)
  final String ctacTlno; // 연락전화번호, 공란 허용
  final String mgcoAptmOdno; // 운용사지정주문번호, 공란 허용
  final String ordSvrDvsnCd; // 주문서버구분코드 (0=Default)

  Map<String, dynamic> toJson() => {
    'CANO': cano,
    'ACNT_PRDT_CD': acntPrdtCd,
    'OVRS_EXCG_CD': ovrsExcgCd,
    'PDNO': pdno,
    'ORD_QTY': ordQty,
    'OVRS_ORD_UNPR': ovrsOrdUnpr,
    'CTAC_TLNO': ctacTlno,
    'MGCO_APTM_ODNO': mgcoAptmOdno,
    'SLL_TYPE': sllType,
    'ORD_SVR_DVSN_CD': ordSvrDvsnCd,
    'ORD_DVSN': ordDvsn,
  };
}

class KisOrderResponse {
  KisOrderResponse({required this.odno, required this.ordTmd});

  final String odno; // 주문번호
  final String ordTmd; // 주문시각

  factory KisOrderResponse.fromJson(Map<String, dynamic> j) {
    final output = _firstOutputMap(j['output']);
    final number = output['ODNO'] ?? output['odno'];
    if (j['rt_cd'] != '0' ||
        number is! String ||
        !RegExp(r'^\d+$').hasMatch(number.trim()) ||
        !number.contains(RegExp(r'[1-9]'))) {
      throw const KisOrderResultUnknownError();
    }
    return KisOrderResponse(
      odno: number.trim(),
      ordTmd: (output['ORD_TMD'] ?? output['ord_tmd'])?.toString() ?? '',
    );
  }
}

class KisCancelRequest {
  KisCancelRequest({
    required this.cano,
    required this.acntPrdtCd,
    required this.ovrsExcgCd,
    required this.pdno,
    required this.orgOdno,
    required this.rvseQty,
    required this.ovrsOrdUnpr,
    this.mgcoAptmOdno = '',
    this.ordSvrDvsnCd = '0',
  });

  final String cano;
  final String acntPrdtCd;
  final String ovrsExcgCd;
  final String pdno;
  final String orgOdno; // 원주문번호
  final String rvseQty; // 취소수량
  final String ovrsOrdUnpr;
  final String mgcoAptmOdno;
  final String ordSvrDvsnCd;

  Map<String, dynamic> toJson() => {
    'CANO': cano,
    'ACNT_PRDT_CD': acntPrdtCd,
    'OVRS_EXCG_CD': ovrsExcgCd,
    'PDNO': pdno,
    'ORGN_ODNO': orgOdno,
    'RVSE_CNCL_DVSN_CD': '02', // 취소
    'ORD_QTY': rvseQty,
    'OVRS_ORD_UNPR': ovrsOrdUnpr,
    'MGCO_APTM_ODNO': mgcoAptmOdno,
    'ORD_SVR_DVSN_CD': ordSvrDvsnCd,
  };
}

Map<String, dynamic> _firstOutputMap(Object? output) {
  if (output is Map<String, dynamic>) return output;
  if (output is List && output.length == 1) {
    final first = output.first;
    if (first is Map<String, dynamic>) return first;
  }
  return const {};
}
