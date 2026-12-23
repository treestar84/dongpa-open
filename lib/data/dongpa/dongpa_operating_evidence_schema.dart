import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

String operatingPlanId(String scope, String checkpoint, String payload) =>
    sha256
        .convert(
          utf8.encode(jsonEncode([scope, checkpoint, jsonDecode(payload)])),
        )
        .toString();

Future<String> archiveOperatingPlan(
  DatabaseExecutor db, {
  required String scope,
  required String checkpointId,
  required String payload,
  required String createdAt,
}) async {
  final plan = jsonDecode(payload) as Map;
  final id = operatingPlanId(scope, checkpointId, payload);
  await db.insert('dongpa_plan_archive', {
    'scope': scope,
    'id': id,
    'checkpoint_id': checkpointId,
    'trading_date': plan['date'],
    'created_at': createdAt,
    'payload': payload,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);
  return id;
}

Future<void> createOperatingEvidence(DatabaseExecutor db) async {
  await db.execute(
    'CREATE TABLE IF NOT EXISTS dongpa_plan_archive (scope TEXT NOT NULL, id TEXT NOT NULL, checkpoint_id TEXT NOT NULL, trading_date TEXT NOT NULL, created_at TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope,id))',
  );
  await db.execute(
    'CREATE TABLE IF NOT EXISTS dongpa_line_dispositions (scope TEXT NOT NULL, id TEXT NOT NULL, checkpoint_id TEXT NOT NULL, plan_id TEXT NOT NULL, trading_date TEXT NOT NULL, line_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope,id), UNIQUE(scope,trading_date,line_id))',
  );
  await db.execute(
    'CREATE TABLE IF NOT EXISTS dongpa_cash_movement_batches (scope TEXT NOT NULL, id TEXT NOT NULL, checkpoint_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope,id))',
  );
  // Preserve old hashes and linked payloads verbatim. This migration supplies
  // references, never reconstructs an execution or grants an approval.
  for (final row in await db.query('dongpa_operating_plans')) {
    await archiveOperatingPlan(
      db,
      scope: row['scope'] as String,
      checkpointId: row['checkpoint_id'] as String,
      payload: row['payload'] as String,
      createdAt: row['created_at'] as String,
    );
  }
  for (final row in await db.query('dongpa_operating_order_links')) {
    await archiveOperatingPlan(
      db,
      scope: row['scope'] as String,
      checkpointId: row['checkpoint_id'] as String,
      payload: row['plan_payload'] as String,
      createdAt: row['plan_created_at'] as String,
    );
  }
}
