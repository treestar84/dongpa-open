import 'dart:convert';

import 'package:decimal/decimal.dart';

import '../../core/trading_date.dart';
import 'dongpa_operating_state.dart';
import 'dongpa_rehearsal.dart';
import 'dongpa_settlement.dart';

enum RehearsalPhase { planned, accepted, completed, damaged }

typedef RehearsalStep = ({RehearsalDay day, int minute, bool closing});
typedef RehearsalAmounts = ({
  Decimal fees,
  Decimal realized,
  Decimal withdrawal,
});

/// A day in the *synthetic* ledger. Do not use broker objects or infer a fill
/// from a planned quantity. A damaged row hides its amounts, not its siblings.
class RehearsalDayReport {
  const RehearsalDayReport._({
    required this.date,
    required this.phase,
    this.lines = const [],
    this.statements = const {},
    this.buySuppressed = false,
    this.amounts,
  });

  final String? date;
  final RehearsalPhase phase;
  final List<DongpaOperatingLine> lines;
  final Map<String, ExecutionStatement> statements;
  final bool buySuppressed;
  final RehearsalAmounts? amounts;

  factory RehearsalDayReport.read(
    Map<String, Object?> row, {
    required Set<String> tradingDates,
  }) {
    final rawDate = row['trading_date'];
    final date = rawDate is String && tradingDates.contains(rawDate)
        ? rawDate
        : null;
    try {
      if (date == null) throw const FormatException();
      parseTradingDate(date);
      final phase = RehearsalPhase.values.byName(row['phase'] as String);
      final data = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
      if (data['source'] != 'synthetic-offline-fixture' ||
          phase == RehearsalPhase.damaged) {
        throw const FormatException();
      }
      final lines = (data['lines'] as List)
          .map(
            (line) =>
                DongpaOperatingLine.fromJson(line as Map<String, dynamic>),
          )
          .toList();
      final expected = {for (final line in lines) line.id: line};
      if (expected.length != lines.length) throw const FormatException();
      final statements = <String, ExecutionStatement>{};
      final closing = data['closing'] as Map<String, dynamic>?;
      if (closing != null) {
        if (closing['source'] != 'synthetic-offline-fixture' ||
            phase == RehearsalPhase.planned) {
          throw const FormatException();
        }
        for (final raw in closing['statements'] as List) {
          final statement = ExecutionStatement.fromJson(
            raw as Map<String, dynamic>,
          );
          final line = expected[statement.lineId];
          if (line == null ||
              statements.containsKey(line.id) ||
              statement.date != date ||
              statement.side != line.side ||
              statement.currency != 'USD' ||
              statement.orderedQty != line.qty ||
              statement.filledQty < 0 ||
              statement.filledQty > line.qty) {
            throw const FormatException();
          }
          statements[line.id] = statement;
        }
        if (statements.length != lines.length) throw const FormatException();
      }
      final settlement = data['settlement'] as Map<String, dynamic>?;
      if ((phase == RehearsalPhase.completed) != (settlement != null) ||
          (settlement != null &&
              (closing == null ||
                  statements.values.any((s) => s.costs == null)))) {
        throw const FormatException();
      }
      return RehearsalDayReport._(
        date: date,
        phase: phase,
        buySuppressed: data['buySuppressed'] as bool,
        lines: List.unmodifiable(lines),
        statements: Map.unmodifiable(statements),
        amounts: settlement == null
            ? null
            : (
                fees: settlementMoney(settlement['feesUsd'] as String),
                realized: settlementMoney(
                  settlement['realizedUsd'] as String,
                  signed: true,
                ),
                withdrawal: settlementMoney(
                  settlement['withdrawalPlannedUsd'] as String,
                ),
              ),
      );
    } on Object {
      // All fields above are untrusted JSON. A bad type or decimal format
      // cannot become a zero cost or escape as an exception during build.
      return RehearsalDayReport._(date: date, phase: RehearsalPhase.damaged);
    }
  }
}

class RehearsalReport {
  const RehearsalReport._(this.days, this.totalFees, this.next);
  final List<RehearsalDayReport> days;
  final Decimal? totalFees;
  final RehearsalStep? next;
  bool get damaged => totalFees == null;

  factory RehearsalReport.read({
    required DongpaRehearsalDefinition definition,
    required int cursor,
    required String status,
    required List<Map<String, Object?>> rows,
  }) {
    final calendar = definition.days;
    if (cursor < 0 ||
        cursor > calendar.length ||
        !const {'running', 'paused', 'completed', 'review'}.contains(status) ||
        (cursor == calendar.length) != (status == 'completed')) {
      throw const FormatException('연습 진행 상태를 확인할 수 없습니다.');
    }
    final dates = {for (final d in calendar) d.date};
    final days = [
      for (final row in rows) RehearsalDayReport.read(row, tradingDates: dates),
    ];
    var valid = days.length >= cursor && days.length <= cursor + 1;
    var fees = Decimal.zero;
    for (var i = 0; i < days.length; i++) {
      final day = days[i];
      if (i >= calendar.length ||
          day.date != calendar[i].date ||
          day.phase == RehearsalPhase.damaged ||
          (day.phase == RehearsalPhase.completed) != (i < cursor)) {
        valid = false;
      }
      if (day.amounts != null) fees += day.amounts!.fees;
    }
    RehearsalStep? next;
    if (valid && cursor < calendar.length && status != 'review') {
      final day = calendar[cursor];
      // A recorded plan may already have a durable intent. Reconcile it at
      // the close as the existing runner does, never replay the morning.
      final closing = days.length > cursor;
      next = (
        day: day,
        minute: closing ? day.closeMinute + 5 : 600,
        closing: closing,
      );
    }
    return RehearsalReport._(
      List.unmodifiable(days),
      valid ? fees : null,
      next,
    );
  }
}
