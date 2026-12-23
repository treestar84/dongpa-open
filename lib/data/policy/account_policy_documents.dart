import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../../core/error.dart';
import '../../domain/orders/order_account_scope.dart';

/// Authority belongs to one account/environment, never to a broker-wide file.
/// Changes to a complete document are serialized by the SQLite transaction.
class AccountPolicyDocuments {
  const AccountPolicyDocuments({required this.scope, required this.database});
  final Future<OrderAccountScope?> Function() scope;
  final Future<Database> Function() database;

  Future<bool> get isScoped async => await scope() != null;

  Future<Map<String, dynamic>?> read(String name) async {
    final key = (await scope())?.key;
    if (key == null) return null;
    return readIn(await database(), key, name);
  }

  static Future<Map<String, dynamic>?> readIn(
    DatabaseExecutor db,
    String scope,
    String name,
  ) async {
    final rows = await db.query(
      'account_policy_documents',
      where: 'scope = ? AND name = ?',
      whereArgs: [scope, name],
    );
    if (rows.isEmpty) return null;
    final raw = jsonDecode(rows.single['payload'] as String);
    if (raw is! Map<String, dynamic>) {
      throw const StorageError('계좌 정책이 손상되었습니다. 복구가 필요합니다.');
    }
    return raw;
  }

  Future<T> update<T>(
    String name,
    Future<T> Function(Map<String, dynamic>) change, {
    required Map<String, dynamic> Function() initial,
  }) async {
    final key = (await scope())?.key;
    if (key == null) throw const StorageError('계좌를 먼저 설정하세요.');
    return (await database()).transaction((tx) async {
      final value = await readIn(tx, key, name) ?? initial();
      final result = await change(value);
      await tx.insert('account_policy_documents', {
        'scope': key,
        'name': name,
        'payload': jsonEncode(value),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return result;
    });
  }

  Future<void> write(String name, Map<String, dynamic> value) =>
      update(name, (current) async {
        current
          ..clear()
          ..addAll(value);
      }, initial: () => {});
}
