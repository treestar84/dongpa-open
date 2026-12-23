class KisCurrentPriceOutput {
  const KisCurrentPriceOutput({
    required this.symbol,
    required this.price,
    required this.previousClose,
    required this.changeRate,
  });

  final String symbol;
  final String price;
  final String previousClose;
  final String changeRate;

  factory KisCurrentPriceOutput.fromJson(Map<String, dynamic> json) {
    return KisCurrentPriceOutput(
      symbol: json['rsym'] as String? ?? '',
      price:
          json['last'] as String? ?? json['ovrs_nmix_prpr'] as String? ?? '0',
      previousClose: json['base'] as String? ?? '',
      changeRate: json['rate'] as String? ?? '',
    );
  }
}
