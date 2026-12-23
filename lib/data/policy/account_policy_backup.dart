import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../../core/error.dart';
import '../bigloop/bigloop_store.dart';
import '../../domain/bigloop/bigloop_models.dart';
import '../../domain/protections/protection_config.dart';
import '../../domain/strategy/strategy_allocation.dart';

void validateAccountPolicyBackup(Map<String, dynamic> snapshot) {
  final rows = snapshot['accountPolicies'];
  if ((snapshot['version'] as int) < 12) {
    if (rows != null) throw const StorageError('계좌 정책에는 version12 백업이 필요합니다.');
    return;
  }
  if (rows is! List) throw const StorageError('계좌 정책 목록이 누락되었습니다.');
  final keys = <String>{};
  for (final raw in rows) {
    if (raw is! Map ||
        raw['scope'] is! String ||
        !RegExp(
          r'^(kis|kiwoom):(live|mock|paper):[a-f0-9]{64}$',
        ).hasMatch(raw['scope'])) {
      throw const StorageError('계좌 정책 범위가 손상되었습니다.');
    }
    if (!keys.add('${raw['scope']}/${raw['name']}')) {
      throw const StorageError('중복 계좌 정책입니다.');
    }
    final json = jsonDecode(raw['payload'] as String) as Map<String, dynamic>;
    switch (raw['name']) {
      case 'bigloop':
        BigLoopStore.validatePolicy(json);
      case 'drawdown':
        DrawdownGateRecord.fromJson(json);
      case 'protections':
        ProtectionSettings.fromStoredJson(json);
      case 'run_states':
        final states = json['states'];
        final ids = <String>{};
        if (states is! List ||
            states.any(
              (s) =>
                  s is! Map ||
                  s['strategy_id'] is! String ||
                  (s['strategy_id'] as String).isEmpty ||
                  !ids.add(s['strategy_id']) ||
                  !strategyRunModes.contains(s['mode']),
            )) {
          throw const StorageError('계좌 운용 모드가 손상되었습니다.');
        }
      default:
        throw const StorageError('지원하지 않는 계좌 정책입니다.');
    }
  }
}

Future<void> restoreAccountPolicies(
  DatabaseExecutor tx,
  Map<String, dynamic> snapshot,
) async {
  // Keep current policy if it already exists: restoring an older backup must not
  // raise a newer limit or erase a newer drawdown. Missing account documents are
  // recoverable, but execution always returns to preview and needs re-approval.
  for (final raw in snapshot['accountPolicies'] as List? ?? []) {
    await tx.insert('account_policy_documents', {
      for (final key in ['scope', 'name', 'payload']) key: raw[key],
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }
  await tx.delete(
    'account_policy_documents',
    where: 'name = ?',
    whereArgs: ['run_states'],
  );
}
