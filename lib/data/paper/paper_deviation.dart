import 'package:collection/collection.dart';
import '../../core/date_format.dart';
import '../../domain/account/account_models.dart';
import 'paper_session_models.dart';

/// 페이퍼 체결가와 실계좌 체결가를 비교해 시뮬레이션 파이프라인의 편차를 기록한다.
class DeviationEntry {
  const DeviationEntry({
    required this.symbol,
    required this.side,
    required this.paperFillPrice,
    required this.actualFillPrice,
  });

  final String symbol;
  final String side;
  final double paperFillPrice;
  final double actualFillPrice;

  double get deviation => paperFillPrice - actualFillPrice;

  double get deviationPct =>
      actualFillPrice == 0 ? 0 : (deviation / actualFillPrice) * 100;
}

class DeviationReport {
  const DeviationReport({this.entries = const []});

  final List<DeviationEntry> entries;

  bool get isEmpty => entries.isEmpty;

  double get avgAbsDeviationPct {
    if (entries.isEmpty) return 0;
    final sum = entries.fold<double>(0, (acc, e) => acc + e.deviationPct.abs());
    return sum / entries.length;
  }
}

/// Only compare an unambiguous pair of full fills from the same exchange
/// session. Multiple candidates cannot establish a comparable execution.
DeviationReport comparePaperVsActual({
  required List<PaperOrder> paperFills,
  required List<FilledOrder> actualFills,
}) {
  final paperGroups = paperFills
      .where(
        (o) =>
            o.status == PaperOrderStatus.filled &&
            o.filledAt != null &&
            o.fillPrice != null &&
            o.fillPrice!.isFinite &&
            o.fillPrice! > 0,
      )
      .groupListsBy(
        (o) => (
          dateCompact(o.filledAt!),
          o.exchange,
          o.symbol,
          o.side,
          o.qty.toDouble(),
        ),
      );
  final actualGroups = actualFills
      .where(
        (o) =>
            o.tradingDate != null &&
            o.filledPrice.isFinite &&
            o.filledPrice > 0 &&
            double.tryParse(o.ordQty) == double.tryParse(o.filledQty),
      )
      .groupListsBy(
        (o) => (
          o.tradingDate!,
          o.exchange,
          o.symbol,
          o.side,
          double.tryParse(o.filledQty),
        ),
      );

  final entries = <DeviationEntry>[];
  for (final group in paperGroups.entries) {
    final actual = actualGroups[group.key];
    if (group.value.length != 1 || actual == null || actual.length != 1) {
      continue;
    }
    final paper = group.value.single;
    entries.add(
      DeviationEntry(
        symbol: paper.symbol,
        side: paper.side,
        paperFillPrice: paper.fillPrice!,
        actualFillPrice: actual.single.filledPrice,
      ),
    );
  }
  return DeviationReport(entries: entries);
}
