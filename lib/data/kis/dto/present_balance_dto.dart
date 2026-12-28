class KisPresentBalancePosition {
  KisPresentBalancePosition({
    required this.reportedQty,
    required this.reportedOrderableQty,
    required this.foreignPurchaseAmount,
    required this.reportedForeignEvalAmount,
    required this.reportedEvalPnlAmount,
    required this.reportedEvalPnlRate,
    required this.symbol,
    required this.baseExchangeRate,
    required this.currency,
    required this.reportedCurrentPrice,
    required this.reportedAveragePrice,
    required this.marketName,
    required this.countryName,
    required this.purchaseRemainingKrw,
    required this.exchangeCode,
    required this.linkedExchangeCode,
  });

  final String? reportedQty;
  String get qty => reportedQty ?? '0';
  final String? reportedOrderableQty;
  String get orderableQty => reportedOrderableQty ?? '0';
  final String foreignPurchaseAmount;
  final String? reportedForeignEvalAmount;
  String get foreignEvalAmount => reportedForeignEvalAmount ?? '0';
  final String? reportedEvalPnlAmount;
  String get evalPnlAmount => reportedEvalPnlAmount ?? '0';
  final String? reportedEvalPnlRate;
  String get evalPnlRate => reportedEvalPnlRate ?? '0';
  final String symbol;
  final String baseExchangeRate;
  final String currency;
  final String? reportedCurrentPrice;
  String get currentPrice => reportedCurrentPrice ?? '0';
  final String? reportedAveragePrice;
  String get averagePrice => reportedAveragePrice ?? '0';
  final String marketName;
  final String countryName;
  final String purchaseRemainingKrw;
  final String exchangeCode;
  final String linkedExchangeCode;

  factory KisPresentBalancePosition.fromJson(Map<String, dynamic> j) =>
      KisPresentBalancePosition(
        reportedQty: _field(j, 'cblc_qty13', aliases: const ['ovrs_cblc_qty']),
        reportedOrderableQty: _field(
          j,
          'ord_psbl_qty1',
          aliases: const ['ord_psbl_qty'],
        ),
        foreignPurchaseAmount: _s(
          j,
          'frcr_pchs_amt',
          aliases: const ['frcr_pchs_amt1', 'pchs_amt'],
        ),
        reportedForeignEvalAmount: _field(
          j,
          'frcr_evlu_amt2',
          aliases: const ['ovrs_stck_evlu_amt'],
        ),
        reportedEvalPnlAmount: _field(
          j,
          'evlu_pfls_amt2',
          aliases: const ['frcr_evlu_pfls_amt', 'ovrs_stck_evlu_pfls_amt'],
        ),
        reportedEvalPnlRate: _field(
          j,
          'evlu_pfls_rt1',
          aliases: const ['evlu_pfls_rt'],
        ),
        symbol: _s(j, 'pdno', aliases: const ['ovrs_pdno', 'ovrs_stck_symb']),
        baseExchangeRate: _s(j, 'bass_exrt'),
        currency: _s(
          j,
          'buy_crcy_cd',
          aliases: const ['tr_crcy_cd', 'crcy_cd'],
        ),
        reportedCurrentPrice: _field(
          j,
          'ovrs_now_pric1',
          aliases: const ['now_pric2'],
        ),
        reportedAveragePrice: _field(
          j,
          'avg_unpr3',
          aliases: const ['pchs_avg_pric'],
        ),
        marketName: _s(j, 'tr_mket_name'),
        countryName: _s(j, 'natn_kor_name'),
        purchaseRemainingKrw: _s(j, 'pchs_rmnd_wcrc_amt'),
        exchangeCode: _s(j, 'ovrs_excg_cd'),
        linkedExchangeCode: _s(j, 'item_lnkg_excg_cd'),
      );
}

class KisPresentBalanceCurrency {
  KisPresentBalanceCurrency({
    required this.currency,
    required this.foreignDepositAmount,
    required this.foreignWithdrawableAmount,
    required this.nextDayForeignWithdrawableAmount,
    required this.firstExchangeRate,
    required this.foreignEvalKrwAmount,
    required this.totalForeignBalance,
  });

  final String currency;
  final String foreignDepositAmount;
  final String foreignWithdrawableAmount;
  final String nextDayForeignWithdrawableAmount;
  final String firstExchangeRate;
  final String foreignEvalKrwAmount;
  final String totalForeignBalance;

  factory KisPresentBalanceCurrency.fromJson(Map<String, dynamic> j) =>
      KisPresentBalanceCurrency(
        currency: _s(j, 'crcy_cd', aliases: const ['buy_crcy_cd']),
        foreignDepositAmount: j['frcr_dncl_amt_2']?.toString() ?? '',
        foreignWithdrawableAmount: _s(j, 'frcr_drwg_psbl_amt_1'),
        nextDayForeignWithdrawableAmount: _s(j, 'nxdy_frcr_drwg_psbl_amt'),
        firstExchangeRate: _s(
          j,
          'frst_bltn_exrt',
          aliases: const ['bass_exrt'],
        ),
        foreignEvalKrwAmount: _s(j, 'frcr_evlu_amt2'),
        totalForeignBalance: _s(j, 'tot_frcr_cblc_smtl'),
      );
}

class KisPresentBalanceSummary {
  KisPresentBalanceSummary({
    required this.purchaseAmountSum,
    required this.reportedEvalAmountSum,
    required this.evalPnlAmountSum,
    required this.depositAmount,
    required this.totalDepositAmount,
    required this.withdrawableTotalAmount,
    required this.reportedForeignEvalTotal,
    required this.purchaseAmountSumKrw,
    required this.evalAmountSumKrw,
    required this.totalEvalPnlAmount,
    required this.totalAssetsAmount,
    required this.cmaEvalAmount,
    required this.evalEarningRate,
    required this.foreignUsableAmount,
    required this.totalForeignBalanceSum,
  });

  final String purchaseAmountSum;
  final String? reportedEvalAmountSum;
  String get evalAmountSum => reportedEvalAmountSum ?? '0';
  final String evalPnlAmountSum;
  final String depositAmount;
  final String totalDepositAmount;
  final String withdrawableTotalAmount;
  final String? reportedForeignEvalTotal;
  String get foreignEvalTotal => reportedForeignEvalTotal ?? '0';
  final String purchaseAmountSumKrw;
  final String evalAmountSumKrw;
  final String totalEvalPnlAmount;
  final String totalAssetsAmount;
  final String cmaEvalAmount;
  final String evalEarningRate;
  final String foreignUsableAmount;
  final String totalForeignBalanceSum;

  factory KisPresentBalanceSummary.fromJson(Map<String, dynamic> j) =>
      KisPresentBalanceSummary(
        purchaseAmountSum: _s(j, 'pchs_amt_smtl'),
        reportedEvalAmountSum: _field(j, 'evlu_amt_smtl'),
        evalPnlAmountSum: _s(j, 'evlu_pfls_amt_smtl'),
        depositAmount: _s(j, 'dncl_amt'),
        totalDepositAmount: _s(j, 'tot_dncl_amt'),
        withdrawableTotalAmount: _s(j, 'wdrw_psbl_tot_amt'),
        reportedForeignEvalTotal: _field(j, 'frcr_evlu_tota'),
        purchaseAmountSumKrw: _s(j, 'pchs_amt_smtl_amt'),
        evalAmountSumKrw: _s(j, 'evlu_amt_smtl_amt'),
        totalEvalPnlAmount: _s(j, 'tot_evlu_pfls_amt'),
        totalAssetsAmount: _s(
          j,
          'tot_asst_amt',
          aliases: const ['tot_asst_amt2'],
        ),
        cmaEvalAmount: j['cma_evlu_amt']?.toString() ?? '',
        evalEarningRate: _s(j, 'evlu_erng_rt1'),
        foreignUsableAmount: _s(j, 'frcr_use_psbl_amt'),
        totalForeignBalanceSum: _s(j, 'tot_frcr_cblc_smtl'),
      );
}

String _s(
  Map<String, dynamic> json,
  String key, {
  List<String> aliases = const [],
}) => _field(json, key, aliases: aliases) ?? '0';

String? _field(
  Map<String, dynamic> json,
  String key, {
  List<String> aliases = const [],
}) {
  final value = json[key];
  if (value != null) return value.toString();
  for (final alias in aliases) {
    final aliasValue = json[alias];
    if (aliasValue != null) return aliasValue.toString();
  }
  return null;
}
