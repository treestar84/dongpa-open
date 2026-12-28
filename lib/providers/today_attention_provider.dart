import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/date_format.dart';
import '../data/account/account_reconciliation.dart';
import '../domain/account/account_evidence.dart';
import 'account_display_provider.dart';
import 'account_reconciliation_provider.dart';
import 'broker_provider.dart';
import 'dongpa_automation_provider.dart';
import 'dongpa_provider.dart';
import 'kis_provider.dart';
import 'orders_provider.dart';
import 'session_provider.dart';
import 'today_approval_provider.dart';

enum TodayCheck {
  halted,
  haltUnknown,
  switching,
  identityFailed,
  disconnected,
  journalLoading,
  journalFailed,
  awaitingReceipt,
  automation,
  comparisonMismatch,
  comparisonMissing,
  fetching,
  queryFailed,
  incomplete,
  futureObservation,
  stale,
  price,
}

enum ObservationState { fresh, fetching, failed, incomplete, future, stale }

typedef TodayAttention = ({TodayCheck reason, int? count});

/// This is a presentation priority list, never permission to place an order.
/// Null means unknown (a zero receipt count must not skip subsequent checks).
List<TodayAttention> prioritizeToday({
  required bool? halted,
  required AccountVisibility account,
  int? awaiting,
  bool journalLoading = false,
  bool automated = false,
  bool? mismatch,
  ObservationState observation = ObservationState.incomplete,
  bool priceVerified = false,
}) {
  final issues = <TodayAttention>[];
  void add(TodayCheck reason, [int? count]) =>
      issues.add((reason: reason, count: count));
  if (halted == null) {
    add(TodayCheck.haltUnknown);
  } else if (halted) {
    add(TodayCheck.halted);
  }
  switch (account) {
    case AccountVisibility.checking:
      add(TodayCheck.switching);
      return issues;
    case AccountVisibility.unavailable:
      add(TodayCheck.identityFailed);
      return issues;
    case AccountVisibility.disconnected:
      add(TodayCheck.disconnected);
      return issues;
    case AccountVisibility.live:
    case AccountVisibility.mock:
      break;
  }
  if (awaiting == null) {
    add(journalLoading ? TodayCheck.journalLoading : TodayCheck.journalFailed);
  } else if (awaiting > 0) {
    add(TodayCheck.awaitingReceipt, awaiting);
  }
  if (automated) add(TodayCheck.automation);
  if (account == AccountVisibility.live && awaiting != null) {
    if (mismatch == null || observation != ObservationState.fresh) {
      add(TodayCheck.comparisonMissing);
    } else if (mismatch) {
      add(TodayCheck.comparisonMismatch);
    }
  }
  switch (observation) {
    case ObservationState.fetching:
      add(TodayCheck.fetching);
    case ObservationState.failed:
      add(TodayCheck.queryFailed);
    case ObservationState.incomplete:
      add(TodayCheck.incomplete);
    case ObservationState.future:
      add(TodayCheck.futureObservation);
    case ObservationState.stale:
      add(TodayCheck.stale);
    case ObservationState.fresh:
      break;
  }
  if (!priceVerified) add(TodayCheck.price);
  return issues;
}

/// Status, runbook and comparison banners must agree on the evidence. Never
/// infer a match from a cached result while the journal is being replaced.
final todayObservationProvider = Provider.autoDispose<ObservationState>((ref) {
  final account = ref.watch(accountDisplayProvider);
  if (!account.connected) return ObservationState.incomplete;
  final snapshot = ref.watch(accountSnapshotProvider);
  final value = snapshot.asData?.value;
  if (snapshot.isLoading) return ObservationState.fetching;
  if (snapshot.hasError || (value?.errors.isNotEmpty ?? false)) {
    return ObservationState.failed;
  }
  if (value == null ||
      !account.accepts(value.environment) ||
      !isCompleteAccountSnapshot(value)) {
    return ObservationState.incomplete;
  }
  // Expire at the exact two-minute mark and check device-clock jumps on resume.
  ref.watch(sessionNowEtProvider);
  final now = ref.watch(orderClockProvider)();
  final timestamp = value.fetchedAt;
  if (timestamp.isAfter(now)) return ObservationState.future;
  if (accountEvidenceRemaining(timestamp, now) == Duration.zero ||
      !ref.watch(accountEvidenceFreshProvider(timestamp))) {
    return ObservationState.stale;
  }
  return ObservationState.fresh;
});

final todayComparisonProvider =
    Provider.autoDispose<DongpaAccountReconciliation?>((ref) {
      if (ref.watch(accountDisplayProvider).visibility !=
              AccountVisibility.live ||
          ref.watch(todayObservationProvider) != ObservationState.fresh) {
        return null;
      }
      final journal = ref.watch(trackedOrdersProvider);
      if (journal.isLoading || journal.hasError || journal.asData == null) {
        return null;
      }
      return ref.watch(dongpaAccountReconciliationViewProvider);
    });

final todayAttentionProvider = Provider.autoDispose<List<TodayAttention>>((
  ref,
) {
  final halt = ref.watch(haltTrippedProvider);
  final halted = halt.isLoading || halt.hasError ? null : halt.asData?.value;
  final account = ref.watch(accountDisplayProvider);
  if (!account.connected) {
    return prioritizeToday(halted: halted, account: account.visibility);
  }
  final journal = ref.watch(trackedOrdersProvider);
  final awaiting = journal.isLoading || journal.hasError
      ? null
      : journal.asData?.value.where((order) => order.awaitingReceipt).length;
  final observation = ref.watch(todayObservationProvider);
  final comparison = ref.watch(todayComparisonProvider);
  final state = ref.watch(dongpaStateProvider);
  final health = ref.watch(dongpaDataHealthProvider);
  final evidence = health.asData?.value;
  final priceVerified =
      !state.isLoading &&
      !state.hasError &&
      !health.isLoading &&
      !health.hasError &&
      canReviewPrice(evidence) &&
      state.asData?.value.lastPriceDate == dateDash(evidence!.lastPriceDate!);
  return prioritizeToday(
    halted: halted,
    account: account.visibility,
    awaiting: awaiting,
    journalLoading: journal.isLoading,
    automated: ref.watch(dongpaAutomationProvider).running,
    mismatch:
        comparison == null ||
            !comparison.holdingComparisonAvailable && !comparison.hasMismatch
        ? null
        : comparison.hasMismatch,
    observation: observation,
    priceVerified: priceVerified,
  );
});
