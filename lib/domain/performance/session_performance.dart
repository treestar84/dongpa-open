import '../../core/date_format.dart';
import '../dongpa/dongpa_types.dart';
import '../nyse/nyse_calendar_store.dart';
import '../orders/session_timeline.dart';
import 'daily_performance.dart';

typedef PerformanceBasis = ({
  String date,
  String priceDate,
  PerformancePhase phase,
});

/// An ET calculation can be ahead of the last bar before the exchange
/// closes. Once the closing instant is reached, require that day's bar.
PerformanceBasis? performanceBasis(DateTime nowEt) {
  if (sessionDay(nowEt) != SessionDay.trading) return null;
  final closed =
      nowEt.hour * 60 + nowEt.minute >= NyseCalendarStore.closeMinute(nowEt);
  final priceDay = closed ? nowEt : adjacentSessionDay(nowEt, previous: true);
  if (priceDay == null) return null;
  return (
    date: dateDash(nowEt),
    priceDate: dateDash(priceDay),
    phase: closed ? PerformancePhase.afterClose : PerformancePhase.beforeClose,
  );
}

enum PerformanceHold {
  calendar,
  calculation,
  price,
  figures,
  sessionChanged,
  strongerRecord,
  source,
}

enum PerformanceStatus { deferred, saveFailed, checklistFailed, saved }

/// Only a successful write can be used to mark the account checklist.
class PerformanceResult {
  const PerformanceResult.deferred(this.reason)
    : status = PerformanceStatus.deferred,
      entry = null;
  const PerformanceResult.saveFailed()
    : status = PerformanceStatus.saveFailed,
      reason = null,
      entry = null;
  const PerformanceResult.checklistFailed(DailyPerformance record)
    : status = PerformanceStatus.checklistFailed,
      reason = null,
      entry = record;
  const PerformanceResult.saved(DailyPerformance record)
    : status = PerformanceStatus.saved,
      reason = null,
      entry = record;

  final PerformanceStatus status;
  final PerformanceHold? reason;
  final DailyPerformance? entry;
}

/// Return either the verified input to storage or an explicit hold. The
/// high-water mark is only available inside the file's write transaction.
({DailyPerformance? entry, PerformanceHold? hold}) assessPerformance(
  DongpaState state,
  PerformanceBasis? basis,
) {
  if (basis == null) return (entry: null, hold: PerformanceHold.calendar);
  if (state.mobileView.asOfDate != basis.date) {
    return (entry: null, hold: PerformanceHold.calculation);
  }
  if (state.lastPriceDate != basis.priceDate) {
    return (entry: null, hold: PerformanceHold.price);
  }
  final entry = DailyPerformance(
    date: basis.date,
    priceDate: basis.priceDate,
    phase: basis.phase,
    totalAssets: state.totalAssets,
    cashBalance: state.cashBalance,
    holdingQty: state.holdingQty,
    realizedPnlToDate: state.totalRealizedPnl,
    unrealizedPnl: state.mobileSummary.unrealizedPnl,
    drawdownRate: 0,
  );
  if (!entry.hasValidFigures) {
    return (entry: null, hold: PerformanceHold.figures);
  }
  return (entry: entry, hold: null);
}
