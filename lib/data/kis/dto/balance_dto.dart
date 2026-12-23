class KisBalanceOutput1 {
  KisBalanceOutput1({
    required this.ovrsStkEvluAmt,
    required this.ovrsPchs,
    required this.ovrsStckEvluPflsAmt,
    required this.totEvluPflsAmt,
    required this.totPldgEvalAmt,
    required this.nasdEvluAmt,
    required this.nyseEvluAmt,
    required this.amexEvluAmt,
    required this.frcaBlncAmt,
    required this.prsmmNxdyFrcaAmt,
    required this.rslflPrfitLossAmt,
    required this.bfDayFrcaBlncAmt,
  });

  final String ovrsStkEvluAmt; // 해외주식 평가금액
  final String ovrsPchs; // 해외주식 매입금액
  final String ovrsStckEvluPflsAmt; // 해외주식 평가손익금액
  final String totEvluPflsAmt; // 총 평가손익금액
  final String totPldgEvalAmt; // 총 담보 평가금액
  final String nasdEvluAmt; // NASD 평가금액
  final String nyseEvluAmt; // NYSE 평가금액
  final String amexEvluAmt; // AMEX 평가금액
  final String frcaBlncAmt; // 외화잔고금액
  final String prsmmNxdyFrcaAmt; // 익일 추정 외화금액
  final String rslflPrfitLossAmt; // 실현손익금액
  final String bfDayFrcaBlncAmt; // 전일 외화잔고금액

  factory KisBalanceOutput1.fromJson(Map<String, dynamic> j) =>
      KisBalanceOutput1(
        ovrsStkEvluAmt: j['ovrs_stck_evlu_amt'] as String? ?? '0',
        ovrsPchs: j['ovrs_pchs'] as String? ?? '0',
        ovrsStckEvluPflsAmt:
            j['ovrs_stck_evlu_pfls_amt'] as String? ??
            j['frcr_evlu_pfls_amt'] as String? ??
            '0',
        totEvluPflsAmt: j['tot_evlu_pfls_amt'] as String? ?? '0',
        totPldgEvalAmt: j['tot_pldg_eval_amt'] as String? ?? '0',
        nasdEvluAmt: j['nasd_evlu_amt'] as String? ?? '0',
        nyseEvluAmt: j['nyse_evlu_amt'] as String? ?? '0',
        amexEvluAmt: j['amex_evlu_amt'] as String? ?? '0',
        frcaBlncAmt: j['frca_blnc_amt'] as String? ?? '0',
        prsmmNxdyFrcaAmt: j['prsmm_nxdy_frca_amt'] as String? ?? '0',
        rslflPrfitLossAmt: j['rslfl_prfit_loss_amt'] as String? ?? '0',
        bfDayFrcaBlncAmt: j['bf_day_frca_blnc_amt'] as String? ?? '0',
      );
}

class KisBalanceOutput2 {
  KisBalanceOutput2({
    required this.ovrsStkSymb,
    required this.ovrsCblcQty,
    required this.pchsAvgPric,
    required this.ovrsCsblc,
    required this.ovrsStkEvluAmt,
    required this.ovrsStckEvluPflsAmt,
    required this.ovrsExcgCd,
    required this.pchsAmt,
  });

  final String ovrsStkSymb; // 종목코드
  final String ovrsCblcQty; // 잔고수량
  final String pchsAvgPric; // 매입평균가
  final String ovrsCsblc; // 외화잔고
  final String ovrsStkEvluAmt; // 평가금액
  final String ovrsStckEvluPflsAmt; // 평가손익
  final String ovrsExcgCd; // 거래소코드
  final String pchsAmt; // 매입금액

  factory KisBalanceOutput2.fromJson(Map<String, dynamic> j) =>
      KisBalanceOutput2(
        ovrsStkSymb:
            j['ovrs_pdno'] as String? ??
            j['pdno'] as String? ??
            j['ovrs_stck_symb'] as String? ??
            '',
        ovrsCblcQty: j['ovrs_cblc_qty'] as String? ?? '0',
        pchsAvgPric: j['pchs_avg_pric'] as String? ?? '0',
        ovrsCsblc: j['ovrs_csblc'] as String? ?? '0',
        ovrsStkEvluAmt: j['ovrs_stck_evlu_amt'] as String? ?? '0',
        ovrsStckEvluPflsAmt:
            j['ovrs_stck_evlu_pfls_amt'] as String? ??
            j['frcr_evlu_pfls_amt'] as String? ??
            '0',
        ovrsExcgCd: j['ovrs_excg_cd'] as String? ?? '',
        pchsAmt:
            j['pchs_amt'] as String? ?? j['frcr_pchs_amt1'] as String? ?? '0',
      );
}
