class KisOrderableOutput {
  const KisOrderableOutput({
    required this.currency,
    required this.foreignOrderableAmount,
    required this.overseasOrderableAmount,
    required this.maxOrderableQty,
    required this.orderableQty,
    required this.exchangeRate,
  });

  final String currency;
  final String foreignOrderableAmount;
  final String overseasOrderableAmount;
  final String maxOrderableQty;
  final String orderableQty;
  final String exchangeRate;

  factory KisOrderableOutput.fromJson(Map<String, dynamic> json) {
    return KisOrderableOutput(
      currency: json['tr_crcy_cd'] as String? ?? '',
      foreignOrderableAmount: json['ord_psbl_frcr_amt'] as String? ?? '0',
      overseasOrderableAmount: json['ovrs_ord_psbl_amt'] as String? ?? '0',
      maxOrderableQty: json['max_ord_psbl_qty'] as String? ?? '0',
      orderableQty: json['ord_psbl_qty'] as String? ?? '0',
      exchangeRate: json['exrt'] as String? ?? '0',
    );
  }
}
