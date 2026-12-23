import '../dongpa/dongpa_rehearsal_store.dart';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/error.dart';
import '../../core/logger.dart';
import '../orders/order_journal_backup.dart';
import '../orders/halt_switch.dart';
import '../persistence/json_store.dart';
import '../bigloop/bigloop_store.dart';

const _backupFormat = 'dongpa-backup';
const _backupVersion = 2;
int _backupFileSequence = 0;

String _uniqueFileSuffix() =>
    '$pid.${DateTime.now().microsecondsSinceEpoch}.${_backupFileSequence++}';

/// 백업 대상 화이트리스트. `lib/data/persistence/paths.dart` 및 각 스토어
/// (repositories/, orders/, paper/, performance/, protections/, reflection/,
/// regime/, strategy/, kis/mock_submit_history_store)가 실제로 쓰는 파일명만
/// 정확히 나열한다.
///
/// **제외**(의도적):
/// - 재생성 가능한 가격 캐시: `dongpa_db.json`, `backtest_prices_*.json`,
///   `nyse_calendar.json`
/// - 계좌/전략과 무관한 순수 캐시: `symbol_configs.json`,
///   `symbol_positions.json`, `live_gate.json`
/// - 시크릿: API 키(KIS/키움 appkey·appsecret·계좌번호, FRED API 키)는
///   `flutter_secure_storage`에만 저장되어 파일이 아니므로 애초에 백업
///   대상이 될 수 없다. **복원 후에는 설정 탭에서 API 키를 다시 입력해야
///   한다.**
const List<String> backupWhitelistFileNames = [
  // repositories/ — 계좌 무관 전역 설정
  'kis_config.json',
  'kiwoom_config.json',
  'notification_settings.json',
  'broker_selection.json',
  // repositories/ — 계좌별(brokerScope) 설정: kis(접미사 없음)/kiwoom
  'dongpa_config.json',
  'dongpa_config_kiwoom.json',
  'dongpa_v2_config.json',
  'dongpa_v2_config_kiwoom.json',
  'breakout_config.json',
  'breakout_config_kiwoom.json',
  // strategy/
  'strategy_allocations.json',
  'strategy_allocations_kiwoom.json',
  'bigloop_policy.json',
  'bigloop_policy_kiwoom.json',
  'strategy_run_states.json',
  'strategy_run_states_kiwoom.json',
  'formula_route_policy.json',
  'formula_route_policy_kiwoom.json',
  // kis/mock_submit_history_store
  'mock_submit_history.json',
  'mock_submit_history_kiwoom.json',
  // orders/
  'session_checklist.json',
  'session_checklist_kiwoom.json',
  'tracked_orders.json',
  'tracked_orders_kiwoom.json',
  // 재시작 대사 ack — tracked_orders와 함께 복원돼야 이미 표면화한 미기록
  // 체결이 복원 직후 HALT를 다시 트립하지 않는다.
  'reconcile_ack.json',
  'reconcile_ack_kiwoom.json',
  // performance/
  'daily_performance.json',
  'daily_performance_kiwoom.json',
  // protections/
  'protection_settings.json',
  'protection_settings_kiwoom.json',
  // reflection/
  'season_reflections.json',
  'season_reflections_kiwoom.json',
  // paper/
  'paper_session.json',
  'paper_session_kiwoom.json',
  // regime/ — 브로커 무관 전역 파일
  'regime_policy.json',
  'regime_history.json',
  'regime_audit.json',
  'regime_active_override.json',
  'regime_last_applied.json',
  // backtest/ — 브로커 무관 전역 파일(리플레이 실험 기록)
  'backtest_run_history.json',
  'execution_cost_observations.json',
  'execution_cost_observations_kiwoom.json',
];

typedef BackupPreview = ({
  DateTime? createdAt,
  List<String> changed,
  List<String> invalid,
  int? orders,
  int newOrders,
  int ignored,
});
typedef _RestoreInput = ({
  DateTime? createdAt,
  Map<String, String> candidates,
  List<String> ignored,
  List<String> failed,
  Map<String, dynamic>? journal,
});

/// [BackupService.restoreBundle] 결과 요약.
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.restoredFiles,
    required this.ignoredKeys,
    required this.failedFiles,
  });

  /// 화이트리스트에 있어 실제로 복원한 파일명.
  final List<String> restoredFiles;

  /// 백업 파일에는 있었지만 화이트리스트에 없어 무시한 키.
  final List<String> ignoredKeys;

  /// 화이트리스트에 있었지만 쓰기에 실패한 파일명.
  final List<String> failedFiles;

  int get restoredCount => restoredFiles.length;
  int get ignoredCount => ignoredKeys.length;
  int get failedCount => failedFiles.length;
}

/// 설정·운용 기록 백업/복원. 화이트리스트에 정의된 파일만 대상으로 하며,
/// 가격 캐시나 시크릿은 다루지 않는다. [directory]를 주입하면 테스트에서
/// 임시 디렉터리를 대상으로 동작을 검증할 수 있다(기존 스토어 패턴과 동일).
class BackupService {
  const BackupService({Directory? directory, this.orderDatabase})
    : _directory = directory;

  final Directory? _directory;
  final Future<Database> Function()? orderDatabase;

  Future<String> _dataDirPath() async {
    if (_directory != null) return _directory.path;
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  Future<String> _tempDirPath() async {
    if (_directory != null) return _directory.path;
    final dir = await getTemporaryDirectory();
    return dir.path;
  }

  /// 화이트리스트 중 실제로 존재하는 파일들을 하나의 JSON 번들로 묶어
  /// 임시 파일로 쓰고 그 경로를 반환한다.
  Future<String> exportBundle() async {
    final dataDir = await _dataDirPath();
    final files = <String, String>{};
    for (final fileName in backupWhitelistFileNames) {
      final file = File(p.join(dataDir, fileName));
      if (!await file.exists()) continue;
      try {
        final content = await file.readAsString();
        if (!_isJsonDocument(content)) {
          throw StorageError('백업 대상 파일의 JSON 형식이 올바르지 않습니다: $fileName');
        }
        files[fileName] = _backupContent(fileName, content);
      } on FileSystemException catch (e) {
        throw StorageError('백업 대상 파일 읽기 실패: $fileName ($e)');
      }
    }

    final bundle = <String, dynamic>{
      'format': _backupFormat,
      'version': _backupVersion,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'files': files,
      if (orderDatabase != null)
        'order_journal': await OrderJournalBackup.export(
          await orderDatabase!(),
        ),
    };

    final tempDir = await _tempDirPath();
    final timestamp = _timestampToken(DateTime.now());
    final outPath = p.join(
      tempDir,
      'dongpa_backup_${timestamp}_${_uniqueFileSuffix()}.json',
    );
    try {
      await File(outPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(bundle),
        flush: true,
      );
    } on FileSystemException catch (e) {
      throw StorageError('백업 파일 쓰기 실패: $outPath ($e)');
    }
    return outPath;
  }

  static String _timestampToken(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}${two(dt.month)}${two(dt.day)}_'
        '${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
  }

  /// [content](백업 JSON 문자열)를 파싱해 화이트리스트에 있는 파일만
  /// 원자적으로(tmp+rename) 복원한다. format/version이 다르거나 JSON이
  /// 손상됐으면 [StorageError]를 던진다. 개별 파일 쓰기 실패는 결과에
  /// 실패 목록으로 담아 계속 진행한다(부분 실패 허용).
  Future<_RestoreInput> _prepare(String content) async {
    late final Map<String, dynamic> bundle;
    try {
      final decoded = jsonDecode(content);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('백업 파일 형식이 올바르지 않습니다');
      }
      bundle = decoded;
    } catch (e) {
      throw StorageError('백업 파일이 손상되었거나 JSON 형식이 아닙니다: $e');
    }

    if (bundle['format'] != _backupFormat) {
      throw const StorageError('백업 파일 형식(format)이 일치하지 않습니다');
    }
    if (bundle['version'] != 1 && bundle['version'] != _backupVersion) {
      throw StorageError('지원하지 않는 백업 버전입니다: ${bundle['version']}');
    }

    final rawFiles = bundle['files'];
    if (rawFiles is! Map) {
      throw const StorageError('백업 파일에 files 목록이 없습니다');
    }

    final dataDir = await _dataDirPath();
    final ignored = <String>[];
    final failed = <String>[];
    final candidates = <String, String>{};

    final journal = bundle['order_journal'];
    if (journal != null) {
      if (journal is! Map<String, dynamic> || orderDatabase == null) {
        throw const StorageError('주문 DB 백업을 복원할 수 없는 환경입니다.');
      }
      OrderJournalBackup.validate(journal);
    }

    // 모든 내부 파일을 먼저 검증한다. 외부 번들 JSON만 정상이고 내부 설정
    // 문자열이 손상된 경우 정상 파일을 일부 교체한 뒤 뒤늦게 실패하지 않도록,
    // 실제 파일 쓰기는 이 사전검증이 끝난 다음에만 시작한다.
    for (final entry in rawFiles.entries) {
      final fileName = entry.key as String;
      if (!backupWhitelistFileNames.contains(fileName)) {
        ignored.add(fileName);
        continue;
      }
      final value = entry.value;
      if (value is! String) {
        failed.add(fileName);
        continue;
      }
      if (!_isJsonDocument(value)) {
        failed.add(fileName);
        continue;
      }
      candidates[fileName] = _backupContent(fileName, value, restoring: true);
    }

    // A migrated policy is one indivisible generation. Refuse a legacy partial
    // restore rather than silently retaining a newer conflicting authority.
    for (final suffix in ['', '_kiwoom']) {
      final policyName = 'bigloop_policy$suffix.json';
      if (candidates.containsKey(policyName)) {
        BigLoopStore.validatePolicy(
          jsonDecode(candidates[policyName]!) as Map<String, dynamic>,
        );
      } else if (await File(p.join(dataDir, policyName)).exists() &&
          [
            'strategy_allocations',
            'bigloop_plan_current',
            'bigloop_plan_history',
            'bigloop_capital_adjustments',
          ].any((name) => candidates.containsKey('$name$suffix.json'))) {
        throw const StorageError(
          '통합 배분 원장이 있는 기기에는 이전 형식의 배분 파일만 복원할 수 없습니다. 통합 원장이 포함된 백업이 필요합니다.',
        );
      }
    }

    return (
      createdAt: DateTime.tryParse(bundle['created_at']?.toString() ?? ''),
      candidates: candidates,
      ignored: ignored,
      failed: failed,
      journal: journal as Map<String, dynamic>?,
    );
  }

  Future<BackupPreview> preview(String content) async {
    final input = await _prepare(content);
    final dir = await _dataDirPath();
    final changed = <String>[];
    for (final entry in input.candidates.entries) {
      final file = File(p.join(dir, entry.key));
      if (!await file.exists() || await file.readAsString() != entry.value) {
        changed.add(entry.key);
      }
    }
    final orders = input.journal?['orders'] as List?;
    var newOrders = 0;
    if (orders != null) {
      final rows = await (await orderDatabase!()).query(
        'order_journal',
        columns: ['scope', 'id'],
      );
      final existing = {for (final row in rows) (row['scope'], row['id'])};
      newOrders = orders
          .where((o) => !existing.contains((o['scope'], o['id'])))
          .length;
    }
    return (
      createdAt: input.createdAt,
      changed: changed,
      invalid: input.failed,
      ignored: input.ignored.length,
      orders: orders?.length,
      newOrders: newOrders,
    );
  }

  Future<Map<String, dynamic>?> lastRestoreSummary() async =>
      JsonStore.readParsed(
        p.join(await _dataDirPath(), 'last_restore_result.json'),
        (j) {
          if (DateTime.tryParse(j['at'] as String) == null ||
              j['restored'] is! int ||
              j['ignored'] is! int ||
              j['failed'] is! List ||
              !(j['failed'] as List).every(backupWhitelistFileNames.contains)) {
            throw const FormatException('복원 결과 형식 오류');
          }
          return j;
        },
      );

  Future<BackupRestoreResult> restoreBundle(String content) async {
    final input = await _prepare(content);
    final dataDir = await _dataDirPath();
    final (:journal, :candidates, :ignored, :failed, createdAt: _) = input;
    final restored = <String>[];
    // Restore always stops live submission, including restoration of an older
    // JSON-only backup. Never restore a backup's permission to trade.
    await HaltSwitch(
      pathResolver: () async => p.join(dataDir, 'HALT'),
    ).trip('백업 복원 후 계좌·주문 대사가 필요합니다. 자동으로 거래를 재개하지 않습니다.');
    if (journal != null) {
      await OrderJournalBackup.restore(await orderDatabase!(), journal);
      restored.add('trade_bot.db');
    } else if (orderDatabase != null) {
      // JSON-only restores also invalidate any existing permit/checkpoint.
      await (await orderDatabase!()).transaction((txn) async {
        await txn.delete('order_execution_policy_active');
        await txn.delete(
          'account_policy_documents',
          where: 'name = ?',
          whereArgs: ['run_states'],
        );
        await txn.delete('reconciliation_checkpoints');
        await txn.delete('dongpa_operating_active');
        await txn.delete('execution_cost_active');
        await restoreRehearsals(txn, null);
        await txn.delete('dongpa_operating_plans');
        await txn.rawUpdate(
          'UPDATE order_funding_state SET revision = revision + 1',
        );
      });
    }

    for (final entry in candidates.entries) {
      final fileName = entry.key;
      final value = entry.value;
      final path = p.join(dataDir, fileName);
      final tmpPath = '$path.tmp.${_uniqueFileSuffix()}';
      try {
        await File(tmpPath).writeAsString(value, flush: true);
        await File(tmpPath).rename(path);
        restored.add(fileName);
      } catch (e) {
        appLogger.e(
          'BackupService.restoreBundle 파일 쓰기 실패: $fileName',
          error: e,
        );
        try {
          await File(tmpPath).delete();
        } catch (_) {}
        failed.add(fileName);
      }
    }

    try {
      await JsonStore.write(p.join(dataDir, 'last_restore_result.json'), {
        'at': DateTime.now().toUtc().toIso8601String(),
        'restored': restored.length,
        'ignored': ignored.length,
        'failed': failed,
      });
    } catch (error) {
      appLogger.w('복원 결과 요약 저장 실패 (${error.runtimeType})');
    }
    return BackupRestoreResult(
      restoredFiles: restored,
      ignoredKeys: ignored,
      failedFiles: failed,
    );
  }
}

String _backupContent(String name, String content, {bool restoring = false}) {
  if (name != 'kis_config.json' && name != 'kiwoom_config.json') return content;
  final fields = jsonDecode(content);
  if (fields is! Map) throw const StorageError('증권사 설정 백업이 손상되었습니다.');
  final product = fields['account_product_code'];
  // Old JSON files could still contain plaintext credentials. A restored
  // document cannot reference any secure profile already on the destination.
  return jsonEncode({
    if (const {'real', 'mock'}.contains(fields['environment']))
      'environment': fields['environment'],
    if (name == 'kis_config.json' &&
        product is String &&
        RegExp(r'^\d{2}$').hasMatch(product))
      'account_product_code': product,
    if (restoring) 'profile_id': null,
  });
}

bool _isJsonDocument(String content) {
  try {
    final decoded = jsonDecode(content);
    return decoded is Map || decoded is List;
  } catch (_) {
    return false;
  }
}
