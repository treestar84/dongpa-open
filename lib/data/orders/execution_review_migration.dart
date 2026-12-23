import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../domain/orders/order_reconciliation.dart';
import 'broker_observation_store.dart';
import 'tracked_order_store.dart';

/// Historical partial/external fills must not become tradable just because an
/// upgrade (or an older backup) predates durable review holds. Any malformed
/// evidence aborts the database transaction; never silently skip old records.
Future<void> backfillExecutionReviews(DatabaseExecutor db) async {
  final scopes = await db.rawQuery(
    'SELECT DISTINCT scope FROM broker_observations',
  );
  for (final row in scopes) {
    final scope = row['scope'] as String;
    final orders = await db.query(
      'order_journal',
      columns: ['payload'],
      where: 'scope = ?',
      whereArgs: [scope],
    );
    final tracked = orders
        .map(
          (r) => trackedOrderFromJson(
            jsonDecode(r['payload'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
    for (var offset = 0; ; offset += 100) {
      final observations = await db.query(
        'broker_observations',
        where: 'scope = ?',
        whereArgs: [scope],
        orderBy: 'observed_at ASC, digest ASC',
        limit: 100,
        offset: offset,
      );
      for (final r in observations) {
        final observation = BrokerObservation.fromJson(
          jsonDecode(r['payload'] as String) as Map<String, dynamic>,
        );
        final report = reconcileOrders(
          tracked: tracked,
          fills: observation.fills,
          pending: observation.pending,
          asOf: observation.observedAt,
        );
        for (final finding in report.findings) {
          await writeExecutionReviewHold(
            db,
            scope,
            finding,
            observation.observedAt,
          );
        }
      }
      if (observations.length < 100) break;
    }
  }
}
