class KisNccsOutput {
  KisNccsOutput({
    required this.odno,
    this.ordDt,
    required this.orgOdno,
    required this.ovrsStkSymb,
    required this.sllBuyDvsnCd,
    required this.sllBuyDvsnCdName,
    required this.ordQty,
    required this.ordUnpr,
    required this.ordTmd,
    required this.ovrsExcgCd,
    required this.rjctRsn,
    required this.nccsQty,
    required this.prcsTmd,
  });

  final String? ordDt; // 현지 주문일자 (ord_dt)
  final String odno; // 주문번호
  final String orgOdno; // 원주문번호
  final String ovrsStkSymb; // 종목코드
  final String sllBuyDvsnCd; // 매도매수구분코드 (01=매도, 02=매수)
  final String sllBuyDvsnCdName; // 매도매수구분명
  final String ordQty; // 주문수량
  final String ordUnpr; // 주문단가
  final String ordTmd; // 주문시각
  final String ovrsExcgCd; // 거래소코드
  final String rjctRsn; // 거부사유
  final String nccsQty; // 미체결수량
  final String prcsTmd; // 처리시각

  factory KisNccsOutput.fromJson(Map<String, dynamic> j) => KisNccsOutput(
    odno: j['odno'] as String? ?? '',
    ordDt: j['ord_dt'] as String?,
    orgOdno: j['orgn_odno'] as String? ?? j['org_odno'] as String? ?? '',
    ovrsStkSymb: j['pdno'] as String? ?? j['ovrs_stck_symb'] as String? ?? '',
    sllBuyDvsnCd: j['sll_buy_dvsn_cd'] as String? ?? '',
    sllBuyDvsnCdName: j['sll_buy_dvsn_cd_name'] as String? ?? '',
    ordQty: j['ft_ord_qty'] as String? ?? j['ord_qty'] as String? ?? '0',
    ordUnpr: j['ft_ord_unpr3'] as String? ?? j['ord_unpr'] as String? ?? '0',
    ordTmd: j['ord_tmd'] as String? ?? '',
    ovrsExcgCd: j['ovrs_excg_cd'] as String? ?? '',
    rjctRsn: j['rjct_rson'] as String? ?? j['rjct_rsn'] as String? ?? '',
    nccsQty: j['nccs_qty'] as String? ?? '0',
    prcsTmd: j['prcs_tmd'] as String? ?? '',
  );
}
