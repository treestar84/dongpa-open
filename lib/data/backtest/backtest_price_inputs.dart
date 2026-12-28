import '../../domain/backtest/backtest_scenario.dart';
import '../../domain/dongpa/dongpa_types.dart';

enum BacktestInputSource { price, qqq, weeklyRsi }

enum BacktestInputIssue { date, close, order, interval, rsi }

/// Always identifies the row in the original input. No rejected field, path
/// or third-party error text is captured in the exception.
final class BacktestInputError extends FormatException {
  BacktestInputError._(this.sourceKind, int index, this.issue)
    : row = index + 1,
      super('백테스트 시세 입력을 확인하세요.');

  final BacktestInputSource sourceKind;
  final int row;
  final BacktestInputIssue issue;
}

/// Validate the source order before any sorting or cutoff, including when a
/// caller supplies the data directly without reading a persisted price file.
class BacktestPriceInputs {
  BacktestPriceInputs._(this.prices, this.qqq, this.weeklyRsi);
  final List<(DateTime, double)> prices;
  final List<(DateTime, double)> qqq;
  final List<(DateTime, DateTime, double)> weeklyRsi;

  factory BacktestPriceInputs({
    required BacktestStrategy strategy,
    required List<(String, double)> prices,
    required DongpaPriceData signals,
  }) {
    final bars = _daily(prices, BacktestInputSource.price);
    final usesRsi = strategy != BacktestStrategy.breakout;
    // Even with supplied RSI, V2 needs QQQ closes to restore a partial week.
    final usesQqq =
        strategy == BacktestStrategy.dongpaV2 ||
        (usesRsi && signals.weeklyRsiValues.isEmpty);
    return BacktestPriceInputs._(
      bars,
      usesQqq ? _daily(signals.rsiPrices, BacktestInputSource.qqq) : const [],
      usesRsi ? _weekly(signals.weeklyRsiValues) : const [],
    );
  }

  static final _calendarDate = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');

  static DateTime _day(String raw, BacktestInputSource kind, int index) {
    if (raw.length == 10 && _calendarDate.hasMatch(raw)) {
      final year = int.parse(raw.substring(0, 4));
      final month = int.parse(raw.substring(5, 7));
      final day = int.parse(raw.substring(8));
      // These are exchange date labels. Keep local calendar keys and
      // historical warm-up data, including years before 2000.
      final date = DateTime(year, month, day);
      if (year >= 1 &&
          date.year == year &&
          date.month == month &&
          date.day == day) {
        return date;
      }
    }
    throw BacktestInputError._(kind, index, BacktestInputIssue.date);
  }

  static List<(DateTime, double)> _daily(
    List<(String, double)> rows,
    BacktestInputSource kind,
  ) {
    final result = <(DateTime, double)>[];
    for (final (i, (raw, close)) in rows.indexed) {
      final day = _day(raw, kind, i);
      if (!close.isFinite || close <= 0) {
        throw BacktestInputError._(kind, i, BacktestInputIssue.close);
      }
      if (result.isNotEmpty && !day.isAfter(result.last.$1)) {
        throw BacktestInputError._(kind, i, BacktestInputIssue.order);
      }
      result.add((day, close));
    }
    return List.unmodifiable(result);
  }

  static List<(DateTime, DateTime, double)> _weekly(
    List<(String, String, double)> rows,
  ) {
    const kind = BacktestInputSource.weeklyRsi;
    final result = <(DateTime, DateTime, double)>[];
    for (final (i, (rawStart, rawEnd, rsi)) in rows.indexed) {
      final start = _day(rawStart, kind, i);
      final end = _day(rawEnd, kind, i);
      if (end.isBefore(start) ||
          (result.isNotEmpty && !start.isAfter(result.last.$2))) {
        throw BacktestInputError._(kind, i, BacktestInputIssue.interval);
      }
      if (!rsi.isFinite || rsi < 0 || rsi > 100) {
        throw BacktestInputError._(kind, i, BacktestInputIssue.rsi);
      }
      result.add((start, end, rsi));
    }
    return List.unmodifiable(result);
  }
}
