import 'dart:convert';
import 'dart:math';
import 'package:sqflite/sqflite.dart';

import '../../domain/dongpa/dongpa_rehearsal.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import '../../domain/dongpa/dongpa_operating_state.dart';
import 'dongpa_day_settlement.dart';

String rehearsalNonce() => List.generate(
  24,
  (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

class DongpaRehearsalSnapshot {
  DongpaRehearsalSnapshot(this.row);
  final Map<String, Object?> row;
  String get id => row['id'] as String;
  String get status => row['status'] as String;
  String? get message => row['message'] as String?;
  int get cursor => row['cursor'] as int;
  DongpaRehearsalDefinition get definition =>
      DongpaRehearsalDefinition.fromJson(
        jsonDecode(row['definition'] as String) as Map<String, dynamic>,
      );
  DongpaLedger get ledger => DongpaLedger.fromJson(
    jsonDecode(row['ledger'] as String) as Map<String, dynamic>,
  );
}

class DongpaRehearsalStore {
  const DongpaRehearsalStore(this.database);
  final Future<Database> Function() database;
  Future<DongpaRehearsalSnapshot> create(
    DongpaRehearsalDefinition definition,
  ) async {
    DongpaRehearsalDefinition.fromJson(definition.toJson());
    final id = rehearsalNonce();
    final now = DateTime.now().toUtc().toIso8601String();
    final row = <String, Object?>{
      'id': id,
      'definition': jsonEncode(definition.toJson()),
      'ledger': jsonEncode(
        DongpaLedger.initial(
          definition.config,
          definition.initialAsOf,
        ).toJson(),
      ),
      'status': 'paused',
      'cursor': 0,
      'revision': 0,
      'run_token': null,
      'message': null,
      'created_at': now,
      'updated_at': now,
    };
    await (await database()).insert('dongpa_rehearsal_sessions', row);
    return DongpaRehearsalSnapshot(row);
  }

  Future<DongpaRehearsalSnapshot?> latest() async {
    final rows = await (await database()).query(
      'dongpa_rehearsal_sessions',
      orderBy: 'created_at DESC, rowid DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : DongpaRehearsalSnapshot(rows.single);
  }

  Future<DongpaRehearsalSnapshot> read(String id) async =>
      readRehearsal(await database(), id);
  Future<List<Map<String, Object?>>> days(String id) async =>
      (await database()).query(
        'dongpa_rehearsal_days',
        where: 'session_id = ?',
        whereArgs: [id],
        orderBy: 'trading_date',
      );
  Future<void> recover() async {
    await (await database()).rawUpdate(
      "UPDATE dongpa_rehearsal_sessions SET status = 'paused', run_token = NULL, revision = revision + 1, message = '앱 재시작 후 명시적으로 다시 시작하세요.' WHERE status = 'running'",
    );
  }

  Future<String> start(String id) async {
    final token = rehearsalNonce();
    await (await database()).transaction((txn) async {
      final session = await readRehearsal(txn, id);
      if (session.status != 'paused') {
        throw const SettlementReviewRequired('완료되었거나 사람 확인이 필요한 세션입니다.');
      }
      await txn.update(
        'dongpa_rehearsal_sessions',
        {
          'status': 'running',
          'run_token': token,
          'revision': (session.row['revision'] as int) + 1,
          'message': null,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await rehearsalEvent(txn, id, 'start', {'permission': 'offline-only'});
    });
    return token;
  }

  Future<void> pause(String id, {String? token}) async {
    await (await database()).update(
      'dongpa_rehearsal_sessions',
      {'status': 'paused', 'run_token': null},
      where:
          "id = ? AND status = 'running'${token == null ? '' : ' AND run_token = ?'}",
      whereArgs: [id, ?token],
    );
  }
}

Future<DongpaRehearsalSnapshot> readRehearsal(
  DatabaseExecutor db,
  String id,
) async {
  final rows = await db.query(
    'dongpa_rehearsal_sessions',
    where: 'id = ?',
    whereArgs: [id],
  );
  if (rows.length != 1) throw const SettlementReviewRequired('리허설 세션이 없습니다.');
  final session = DongpaRehearsalSnapshot(rows.single);
  session.definition;
  session.ledger;
  return session;
}

Future<void> requireRehearsalPermit(
  DatabaseExecutor db,
  String id,
  String token,
) async {
  final row = (await readRehearsal(db, id)).row;
  if (row['status'] != 'running' || row['run_token'] != token) {
    throw const RehearsalStopped();
  }
}

class RehearsalStopped implements Exception {
  const RehearsalStopped();
}

Future<void> rehearsalEvent(
  DatabaseExecutor db,
  String id,
  String kind,
  Object payload,
) async {
  await db.insert('dongpa_rehearsal_events', {
    'session_id': id,
    'at': DateTime.now().toUtc().toIso8601String(),
    'kind': kind,
    'payload': jsonEncode(payload),
  });
}

/// Backups contain evidence, never the in-memory permission token. Restore a
/// whole missing session; never splice future days into an older existing ledger.
Future<Map<String, Object?>> exportRehearsals(DatabaseExecutor db) async => {
  'sessions': [
    for (final r in await db.query('dongpa_rehearsal_sessions'))
      {...r, 'run_token': null},
  ],
  'days': await db.query('dongpa_rehearsal_days'),
  'intents': await db.query('dongpa_rehearsal_intents'),
  'receipts': await db.query('dongpa_rehearsal_receipts'),
  'events': await db.query(
    'dongpa_rehearsal_events',
    columns: ['session_id', 'at', 'kind', 'payload'],
    orderBy: 'seq',
  ),
};
void validateRehearsals(Map<String, dynamic> value) {
  for (final key in ['sessions', 'days', 'intents', 'receipts', 'events']) {
    if (value[key] is! List) throw const FormatException('리허설 백업 목록 오류');
  }
  final ids = <String>{};
  for (final raw in value['sessions'] as List) {
    final session = DongpaRehearsalSnapshot(
      Map<String, Object?>.from(raw as Map),
    );
    final definition = session.definition;
    if (!RegExp(r'^[a-f0-9]{48}$').hasMatch(session.id) ||
        !ids.add(session.id) ||
        !const {
          'paused',
          'running',
          'review',
          'completed',
        }.contains(session.status) ||
        raw['run_token'] != null ||
        raw['revision'] is! int ||
        (raw['revision'] as int) < 0 ||
        DateTime.tryParse(raw['created_at'] as String) == null ||
        DateTime.tryParse(raw['updated_at'] as String) == null ||
        (raw['last_tick'] != null &&
            DateTime.tryParse(raw['last_tick'] as String) == null) ||
        session.cursor < 0 ||
        session.cursor > definition.days.length ||
        session.ledger.state.completedDays != session.cursor ||
        (session.status == 'completed' &&
            session.cursor != definition.days.length)) {
      throw const FormatException('리허설 백업 세션 오류');
    }
    final dayRows =
        (value['days'] as List)
            .where((r) => r['session_id'] == session.id)
            .toList()
          ..sort(
            (a, b) => (a['trading_date'] as String).compareTo(
              b['trading_date'] as String,
            ),
          );
    if (dayRows.length < session.cursor ||
        dayRows.length > session.cursor + 1) {
      throw const FormatException('리허설 확정 거래일 증거가 누락되었습니다.');
    }
    var ledger = DongpaLedger.initial(
      definition.config,
      definition.initialAsOf,
    );
    for (var i = 0; i < dayRows.length; i++) {
      final row = dayRows[i];
      if (i >= definition.days.length ||
          row['trading_date'] != definition.days[i].date ||
          !const {
            'planned',
            'accepted',
            'completed',
            'review',
          }.contains(row['phase']) ||
          (i < session.cursor && row['phase'] != 'completed') ||
          (i == session.cursor && row['phase'] == 'completed')) {
        throw const FormatException('리허설 일별 실행 단계가 맞지 않습니다.');
      }
      final payload =
          jsonDecode(row['payload'] as String) as Map<String, dynamic>;
      final lines = (payload['lines'] as List)
          .map(
            (l) => DongpaOperatingLine.fromJson(
              Map<String, dynamic>.from(l as Map),
            ),
          )
          .toList();
      if (lines.map((l) => l.id).toSet().length != lines.length ||
          payload['configHash'] !=
              rehearsalDigest(definition.config.toJson())) {
        throw const FormatException('리허설 계획 증거 오류');
      }
      for (final key in ['intents', 'receipts']) {
        final rows = (value[key] as List)
            .where(
              (r) =>
                  r['session_id'] == session.id &&
                  r['trading_date'] == row['trading_date'],
            )
            .toList();
        if ((row['phase'] == 'accepted' || row['phase'] == 'completed') &&
            rows.length != lines.length) {
          throw const FormatException('리허설 접수 증거 누락');
        }
        for (final item in rows) {
          final data =
              jsonDecode(item['payload'] as String) as Map<String, dynamic>;
          final matching = lines.where((l) => l.id == item['line_id']).toList();
          if (matching.length != 1 ||
              data['date'] != row['trading_date'] ||
              data['source'] != 'offline-only' ||
              rehearsalDigest(data['line']) !=
                  rehearsalDigest(matching.single.toJson()) ||
              (key == 'receipts' &&
                  (data['orderId'] !=
                          'paper-${session.id}-${row['trading_date']}-${item['line_id']}' ||
                      DateTime.tryParse(data['acceptedAt'] as String) ==
                          null))) {
            throw const FormatException('리허설 접수/계획 연결 증거 오류');
          }
        }
      }
      if (i < session.cursor) {
        final closing = payload['closing'] as Map;
        final actual = settleDongpaDay(
          opening: ledger,
          config: definition.config,
          date: definition.days[i].date,
          mode: definition.days[i].mode,
          lines: lines,
          statements: (closing['statements'] as List)
              .map(
                (s) => ExecutionStatement.fromJson(
                  Map<String, dynamic>.from(s as Map),
                ),
              )
              .toList(),
          closingCashUsd: closing['cashUsd'] as String,
          closingQty: closing['qty'] as int,
          paper: true,
        );
        if (rehearsalDigest(actual.toJson()) !=
            rehearsalDigest(payload['settlement'])) {
          throw const FormatException('리허설 정산 결과 증거 오류');
        }
        ledger = actual.ledger;
      }
    }
    if (rehearsalDigest(ledger.toJson()) !=
        rehearsalDigest(session.ledger.toJson())) {
      throw const FormatException('리허설 확정 원장이 일별 정산과 다릅니다.');
    }
  }
  for (final key in ['days', 'intents', 'receipts', 'events']) {
    final unique = <String>{};
    for (final raw in value[key] as List) {
      if (!ids.contains(raw['session_id']) ||
          jsonDecode(raw['payload'] as String) is! Map) {
        throw const FormatException('리허설 백업 증거 오류');
      }
      if (key != 'events' &&
          !unique.add(
            '${raw['session_id']}:${raw['trading_date']}:${raw['line_id'] ?? ''}',
          )) {
        throw const FormatException('리허설 백업 중복');
      }
      if ((key == 'intents' || key == 'receipts') &&
          !(value['days'] as List).any(
            (d) =>
                d['session_id'] == raw['session_id'] &&
                d['trading_date'] == raw['trading_date'],
          )) {
        throw const FormatException('일별 계획이 없는 접수 기록');
      }
      if (key == 'events' &&
          (DateTime.tryParse(raw['at'] as String) == null ||
              raw['kind'] is! String)) {
        throw const FormatException('리허설 이벤트 오류');
      }
    }
  }
}

Future<void> restoreRehearsals(
  DatabaseExecutor db,
  Map<String, dynamic>? snapshot,
) async {
  await db.rawUpdate(
    "UPDATE dongpa_rehearsal_sessions SET status = CASE WHEN status = 'running' THEN 'paused' ELSE status END, run_token = NULL, revision = revision + 1",
  );
  if (snapshot == null) return;
  validateRehearsals(snapshot);
  for (final raw in snapshot['sessions'] as List) {
    if ((await db.query(
      'dongpa_rehearsal_sessions',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [raw['id']],
    )).isNotEmpty) {
      continue;
    }
    await db.insert('dongpa_rehearsal_sessions', {
      for (final key in [
        'id',
        'definition',
        'ledger',
        'cursor',
        'revision',
        'message',
        'last_tick',
        'created_at',
        'updated_at',
      ])
        key: raw[key],
      'run_token': null,
      'status': raw['status'] == 'running' ? 'paused' : raw['status'],
    });
    for (final key in ['days', 'intents', 'receipts', 'events']) {
      for (final item in (snapshot[key] as List).where(
        (r) => r['session_id'] == raw['id'],
      )) {
        final columns = key == 'events'
            ? ['session_id', 'at', 'kind', 'payload']
            : key == 'days'
            ? ['session_id', 'trading_date', 'phase', 'payload']
            : ['session_id', 'trading_date', 'line_id', 'payload'];
        await db.insert('dongpa_rehearsal_$key', {
          for (final column in columns) column: item[column],
        });
      }
    }
  }
}
