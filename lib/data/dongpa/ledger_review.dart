import 'package:decimal/decimal.dart';

import '../../core/trading_date.dart';
import '../../domain/dongpa/dongpa_types.dart';
import 'lot_cost.dart';

enum LedgerKind { projection, noBuy, open, closed, invalid }

DateTime? reviewDate(String? raw) {
  if (raw == null) return null;
  try {
    return parseDashedTradingDate(raw);
  } on FormatException {
    return null;
  }
}

bool _positive(double? value) => value != null && value.isFinite && value > 0;

class LedgerEntry {
  const LedgerEntry._(this.row, this.kind, {this.issue, this.cost});
  final DongpaBoardRow row;
  final LedgerKind kind;
  final String? issue;
  final LotCost? cost;
  bool get hasExit =>
      row.sellDate != null ||
      row.sellFillPrice != null ||
      row.sellAmount != null ||
      row.sellCommissionSec != null ||
      row.realizedPnl != null;
  bool get mismatch => cost != null && cost!.difference != Decimal.zero;
  bool get stopped =>
      kind == LedgerKind.closed && row.sellDate == row.stopLossDate;
  bool get costProblem =>
      kind != LedgerKind.projection && hasExit && (cost == null || mismatch);

  factory LedgerEntry(DongpaBoardRow row, String? through) {
    LedgerEntry bad(String reason) =>
        LedgerEntry._(row, LedgerKind.invalid, issue: reason);
    if (row.isProjection) return LedgerEntry._(row, LedgerKind.projection);
    if (reviewDate(row.date) == null || through == null) {
      return bad('원장 날짜 확인 필요');
    }
    if (!_positive(row.closePrice)) return bad('종가 확인 필요');
    final empty = LedgerEntry._(row, LedgerKind.noBuy);
    if (row.buyFillPrice == null &&
        row.buyQty == null &&
        row.buyAmount == null &&
        row.buyCommission == null &&
        !empty.hasExit) {
      return empty;
    }
    if (!_positive(row.buyFillPrice) || (row.buyQty ?? 0) <= 0) {
      return bad('매수 기록 확인 필요');
    }
    if (!empty.hasExit) return LedgerEntry._(row, LedgerKind.open);
    if (reviewDate(row.sellDate) == null ||
        row.sellDate!.compareTo(row.date) < 0 ||
        row.sellDate!.compareTo(through) > 0) {
      return bad('매도일 누락 또는 계산 범위 밖');
    }
    if (row.realizedPnl?.isFinite != true) return bad('실현손익 확인 필요');
    final check = LotCost.check(row);
    return LedgerEntry._(
      row,
      LedgerKind.closed,
      cost: check.cost,
      issue: check.reason,
    );
  }

  bool matches(String query) {
    final fields = [
      row.date,
      if (row.sellDate != null) row.sellDate!,
      row.mode.toLowerCase(),
    ];
    return query.trim().toLowerCase().split(RegExp(r'\s+')).every((term) {
      if (term.startsWith('s') && int.tryParse(term.substring(1)) != null) {
        return term == 's${row.season}';
      }
      if (term.startsWith('d') && int.tryParse(term.substring(1)) != null) {
        return term == 'd${row.tradingDay}';
      }
      return fields.any((s) => s.contains(term));
    });
  }
}

class LedgerPeriod {
  LedgerPeriod._(this.label);
  final String label;
  DongpaBoardRow? _end;
  DongpaBoardRow? get end => _end;
  final List<LedgerEntry> _entries = [];
  List<LedgerEntry> get entries => List.unmodifiable(_entries);
  Decimal _total = Decimal.zero;
  Decimal get total => _total;
  int get wins => _entries.where((e) => e.row.realizedPnl! > 0).length;
  int get losses => _entries.where((e) => e.row.realizedPnl! < 0).length;
  int get flats => _entries.length - wins - losses;

  void _add(LedgerEntry e) {
    _entries.add(e);
    _total += Decimal.parse(e.row.realizedPnl!.toString());
  }
}

class LedgerCosts {
  LedgerCosts._(List<LedgerEntry> entries) {
    for (final e in entries) {
      if (e.costProblem) _problems.add(e);
      if (e.mismatch) _mismatches++;
      final cost = e.cost;
      if (cost == null) continue;
      _count++;
      _gross += cost.gross;
      _buyFees += cost.buyFee;
      _sellFees += cost.sellFee;
      _recalculated += cost.net;
      _recorded += cost.recorded;
    }
  }
  final List<LedgerEntry> _problems = [];
  int _count = 0, _mismatches = 0;
  Decimal _gross = Decimal.zero,
      _buyFees = Decimal.zero,
      _sellFees = Decimal.zero,
      _recalculated = Decimal.zero,
      _recorded = Decimal.zero;
  List<LedgerEntry> get problems => List.unmodifiable(_problems);
  int get count => _count;
  int get mismatches => _mismatches;
  Decimal get gross => _gross;
  Decimal get buyFees => _buyFees;
  Decimal get sellFees => _sellFees;
  Decimal get recalculated => _recalculated;
  Decimal get recorded => _recorded;
  Decimal get adjustment => recalculated - (gross - buyFees - sellFees);
  Decimal get difference => recorded - recalculated;
}

/// Index one immutable calculation. A damaged time axis cannot be repaired by
/// sorting or silently joining across a missing observation.
class LedgerReview {
  LedgerReview(List<DongpaBoardRow> records) {
    String? through;
    var datesOk = true;
    var figuresOk = true;
    var projected = false;
    final completed = <DongpaBoardRow>[];
    for (final row in records) {
      if (row.isProjection) {
        projected = true;
        continue;
      }
      if (projected ||
          reviewDate(row.date) == null ||
          (through != null && through.compareTo(row.date) >= 0)) {
        datesOk = false;
      }
      if (!_positive(row.totalAssets) || !_positive(row.closePrice)) {
        figuresOk = false;
      }
      through = row.date;
      completed.add(row);
    }
    projectionCount = records.length - completed.length;
    seriesIssue = !datesOk
        ? '원장 날짜가 잘못되었거나 중복·역전되어 집계를 보류합니다.'
        : !figuresOk
        ? '원장 자산 또는 종가가 유효하지 않아 기간 비교를 보류합니다.'
        : null;
    observations = seriesIssue == null
        ? List.unmodifiable(completed)
        : const [];
    entries = List.unmodifiable([
      for (final r in records) LedgerEntry(r, datesOk ? through : null),
    ]);
    closed = List.unmodifiable(
      entries.where((e) => e.kind == LedgerKind.closed),
    );
    final byMonth = <String, LedgerPeriod>{};
    final bySeason = <int, LedgerPeriod>{};
    LedgerPeriod month(String date) {
      final id = date.substring(0, 7);
      return byMonth.putIfAbsent(id, () => LedgerPeriod._(id));
    }

    LedgerPeriod season(int id) =>
        bySeason.putIfAbsent(id, () => LedgerPeriod._('시즌 $id'));
    if (datesOk) {
      for (final e in entries) {
        final r = e.row;
        if (r.isProjection) continue;
        final end = _positive(r.totalAssets) && _positive(r.closePrice)
            ? r
            : null;
        month(r.date)._end = end;
        season(r.season)._end = end;
        if (e.kind != LedgerKind.closed) continue;
        month(r.sellDate!)._add(e);
        season(r.season)._add(e);
      }
    }
    months = List.unmodifiable(
      byMonth.values.toList()..sort((a, b) => b.label.compareTo(a.label)),
    );
    seasons = List.unmodifiable(
      (bySeason.keys.toList()..sort((a, b) => b.compareTo(a))).map(
        (key) => bySeason[key]!,
      ),
    );
  }

  late final List<LedgerEntry> entries, closed;
  late final List<LedgerPeriod> months, seasons;
  late final List<DongpaBoardRow> observations;
  late final String? seriesIssue;
  late final int projectionCount;
  late final Decimal realized = months.fold(
    Decimal.zero,
    (sum, m) => sum + m.total,
  );
  late final LedgerCosts costs = LedgerCosts._(entries);
  DongpaBoardRow? get last => observations.lastOrNull;
  LedgerWindow window(int? days) => LedgerWindow._(observations, days);
}

class LedgerWindow {
  LedgerWindow._(List<DongpaBoardRow> observations, int? days) {
    final through = observations.isEmpty
        ? null
        : parseDashedTradingDate(observations.last.date);
    rows = List.unmodifiable(
      days == null
          ? observations
          : observations.where(
              (r) =>
                  calendarDayDifference(
                    through!,
                    parseDashedTradingDate(r.date),
                  ) <
                  days,
            ),
    );
    DongpaBoardRow? high;
    for (final r in rows) {
      if (high == null || r.totalAssets > high.totalAssets) high = r;
      final change = (r.totalAssets - high.totalAssets) / high.totalAssets;
      if (change < _drawdown) {
        _drawdown = change;
        _peak = high;
        _trough = r;
        _recovery = null;
      } else if (_peak != null && r.totalAssets >= _peak!.totalAssets) {
        _recovery ??= r;
      }
    }
  }
  late final List<DongpaBoardRow> rows;
  DongpaBoardRow? _peak, _trough, _recovery;
  double _drawdown = 0;
  DongpaBoardRow? get peak => _peak;
  DongpaBoardRow? get trough => _trough;
  DongpaBoardRow? get recovery => _recovery;
  double get drawdown => _drawdown;
}
