import '../../../core/error.dart';

/// CTRP6548R: fixed, documented category order, settlement basis, KRW.
/// A changed/truncated layout must never turn another asset into RP.
class KisAccountAssets {
  const KisAccountAssets({
    required this.totalAssetsKrw,
    required this.rpAmountKrw,
    required this.includesPromissoryNotes,
    this.foreignRpAmountKrw,
    this.cmaAmountKrw,
  });

  final double totalAssetsKrw;
  final double rpAmountKrw;
  final double? foreignRpAmountKrw;
  final double? cmaAmountKrw;
  final bool includesPromissoryNotes;

  factory KisAccountAssets.fromJson(
    Map<String, dynamic> body, {
    required String accountProductCode,
  }) {
    final rows = body['output1'] ?? body['Output1'];
    final summary = body['output2'] ?? body['Output2'];
    final financial = accountProductCode == '21';
    if (rows is! List ||
        rows.length != (financial ? 17 : 20) ||
        rows.any((row) => row is! Map<String, dynamic>) ||
        summary is! Map<String, dynamic>) {
      throw const ParseError('KIS 계좌자산 항목 구성을 확인할 수 없습니다.');
    }
    double requiredMoney(Object? raw) {
      final n = double.tryParse(
        (raw ?? '').toString().replaceAll(',', '').trim(),
      );
      if (n == null || !n.isFinite || n < 0) {
        throw const ParseError('KIS 계좌자산 금액이 누락되거나 잘못되었습니다.');
      }
      return n;
    }

    final rp = requiredMoney(rows[financial ? 6 : 7]['evlu_amt']);
    final foreignRp = financial ? requiredMoney(rows[7]['evlu_amt']) : null;
    return KisAccountAssets(
      totalAssetsKrw: requiredMoney(summary['tot_asst_amt']),
      rpAmountKrw: rp + (foreignRp ?? 0),
      foreignRpAmountKrw: foreignRp,
      cmaAmountKrw: summary['cma_evlu_amt'] == null
          ? null
          : requiredMoney(summary['cma_evlu_amt']),
      includesPromissoryNotes: !financial,
    );
  }
}
