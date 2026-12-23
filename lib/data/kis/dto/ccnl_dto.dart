class KisCcnlOutput {
  KisCcnlOutput({
    required this.odno,
    this.ordDt,
    required this.ovrsStkSymb,
    required this.sllBuyDvsnCd,
    required this.ordQty,
    required this.ordUnpr,
    required this.chtNoTpCdName,
    required this.ovrsExcgCd,
    required this.ftOrdQty,
    required this.ftCcldUnpr,
    required this.ftCcldAmt,
    required this.nccsQty,
    required this.ordTmd,
  });

  final String? ordDt; // 현지 주문일자 (ord_dt)
  final String odno; // 주문번호
  final String ovrsStkSymb; // 종목코드
  final String sllBuyDvsnCd; // 매도매수구분 (01=매도, 02=매수)
  final String ordQty; // 주문수량
  final String ordUnpr; // 주문단가
  final String chtNoTpCdName; // 처리구분명
  final String ovrsExcgCd; // 거래소코드
  final String ftOrdQty; // 체결수량
  final String ftCcldUnpr; // 체결단가
  final String ftCcldAmt; // 체결금액
  final String nccsQty; // 미체결수량
  final String ordTmd; // 주문시각

  factory KisCcnlOutput.fromJson(Map<String, dynamic> j) => KisCcnlOutput(
    odno: j['odno'] as String? ?? '',
    ordDt: j['ord_dt'] as String?,
    ovrsStkSymb: j['pdno'] as String? ?? j['ovrs_stck_symb'] as String? ?? '',
    sllBuyDvsnCd: j['sll_buy_dvsn_cd'] as String? ?? '',
    ordQty: j['ft_ord_qty'] as String? ?? j['ord_qty'] as String? ?? '0',
    ordUnpr: j['ft_ord_unpr3'] as String? ?? j['ord_unpr'] as String? ?? '0',
    chtNoTpCdName: j['cht_no_tp_cd_name'] as String? ?? '',
    ovrsExcgCd: j['ovrs_excg_cd'] as String? ?? '',
    ftOrdQty: j['ft_ccld_qty'] as String? ?? '',
    ftCcldUnpr:
        j['ft_ccld_unpr3'] as String? ?? j['ft_ccld_unpr'] as String? ?? '0',
    ftCcldAmt:
        j['ft_ccld_amt3'] as String? ?? j['ft_ccld_amt'] as String? ?? '0',
    nccsQty: j['nccs_qty'] as String? ?? '0',
    ordTmd: j['ord_tmd'] as String? ?? '',
  );
}
