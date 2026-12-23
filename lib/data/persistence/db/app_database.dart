import 'package:sqflite/sqflite.dart';

import '../paths.dart';
import '../../orders/execution_review_migration.dart';
import '../../orders/actual_execution_ledger.dart';
import '../../dongpa/dongpa_operating_evidence_schema.dart';

class AppDatabase {
  AppDatabase._();

  static Future<Database>? _opening;

  static Future<Database> get instance async {
    final opening = _opening ??= _openDefault();
    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  static Future<Database> _openDefault() async =>
      open(path: await AppPaths.dbFile());

  /// The injected factory runs the same schema against real SQLite in tests.
  static Future<Database> open({
    required String path,
    DatabaseFactory? factory,
  }) => (factory ?? databaseFactory).openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 13,
      onCreate: (db, version) async {
        await _onCreate(db, 1);
        await _createOrderJournal(db);
        await _createBrokerObservations(db);
        await _createOrderFunding(db);
        await _createOperatingLedger(db);
        await _createRehearsals(db);
        await _createExecutionCosts(db);
        await _createCostBatches(db);
        await _createExecutionPolicies(db);
        await _createOperationAudit(db);
        await createOperatingEvidence(db);
        await _createAccountPolicies(db);
        await _createCancellations(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _createOrderJournal(db);
        if (oldVersion < 3) await _createBrokerObservations(db);
        if (oldVersion < 4) {
          await _createOrderFunding(db);
          await backfillExecutionReviews(db);
        }
        if (oldVersion < 5) {
          await _createOperatingLedger(db);
          await rebuildActualExecutions(db);
        }
        if (oldVersion < 6) await _createRehearsals(db);
        if (oldVersion < 7) await _createExecutionCosts(db);
        if (oldVersion < 8) await _createCostBatches(db);
        if (oldVersion < 9) await _createExecutionPolicies(db);
        if (oldVersion < 10) await _createOperationAudit(db);
        if (oldVersion < 11) await createOperatingEvidence(db);
        if (oldVersion < 12) await _createAccountPolicies(db);
        if (oldVersion < 13) await _createCancellations(db);
      },
      onConfigure: (db) async {
        // Android rejects a result-returning PRAGMA through execute().
        await db.rawQuery('PRAGMA journal_mode=WAL');
        await db.execute('PRAGMA foreign_keys=ON');
        await db.execute('PRAGMA synchronous=FULL');
      },
    ),
  );

  static Future<void> _createCancellations(DatabaseExecutor db) => db.execute(
    'CREATE TABLE IF NOT EXISTS order_cancel_attempts (scope TEXT NOT NULL, trade_date TEXT NOT NULL, exchange TEXT NOT NULL, symbol TEXT NOT NULL, order_no TEXT NOT NULL, quantity INTEGER NOT NULL, at TEXT NOT NULL, receipt TEXT, PRIMARY KEY(scope, trade_date, exchange, symbol, order_no))',
  );

  static Future<void> _createAccountPolicies(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE account_policy_documents (scope TEXT NOT NULL, name TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope, name))',
    );
  }

  static Future<void> _createOperationAudit(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE operation_audit_events (seq INTEGER PRIMARY KEY AUTOINCREMENT, scope TEXT NOT NULL, run_id TEXT NOT NULL, at TEXT NOT NULL, stage TEXT NOT NULL, event TEXT NOT NULL, failure TEXT, trading_date TEXT, row_count INTEGER, elapsed_ms INTEGER, evidence_id TEXT)',
    );
    await db.execute(
      'CREATE TABLE broker_verification_samples (scope TEXT NOT NULL, id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope,id))',
    );
    await db.execute(
      'CREATE INDEX operation_audit_scope ON operation_audit_events(scope, seq)',
    );
  }

  static Future<void> _createExecutionPolicies(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE order_execution_policies (scope TEXT NOT NULL,id TEXT NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(scope,id))',
    );
    await db.execute(
      'CREATE TABLE order_execution_policy_active (scope TEXT PRIMARY KEY,policy_id TEXT NOT NULL,session_id TEXT NOT NULL)',
    );
  }

  static Future<void> _createCostBatches(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE broker_cost_batches (scope TEXT NOT NULL, id TEXT NOT NULL, trading_date TEXT NOT NULL, fetched_at TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope,id))',
    );
  }

  static Future<void> _createExecutionCosts(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE execution_cost_evidence (scope TEXT NOT NULL, id TEXT NOT NULL, execution_key TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope,id))',
    );
    await db.execute(
      'CREATE INDEX execution_cost_lookup ON execution_cost_evidence(scope,execution_key)',
    );
    await db.execute(
      'CREATE TABLE execution_cost_active (scope TEXT NOT NULL, execution_key TEXT NOT NULL, evidence_id TEXT NOT NULL, PRIMARY KEY(scope,execution_key))',
    );
  }

  static Future<void> _createRehearsals(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE dongpa_rehearsal_sessions (id TEXT PRIMARY KEY, definition TEXT NOT NULL, ledger TEXT NOT NULL, status TEXT NOT NULL, cursor INTEGER NOT NULL, revision INTEGER NOT NULL, run_token TEXT, message TEXT, last_tick TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE dongpa_rehearsal_days (session_id TEXT NOT NULL, trading_date TEXT NOT NULL, phase TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(session_id,trading_date))',
    );
    for (final name in ['intents', 'receipts']) {
      await db.execute(
        'CREATE TABLE dongpa_rehearsal_$name (session_id TEXT NOT NULL, trading_date TEXT NOT NULL, line_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(session_id,trading_date,line_id))',
      );
    }
    await db.execute(
      'CREATE TABLE dongpa_rehearsal_events (seq INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, at TEXT NOT NULL, kind TEXT NOT NULL, payload TEXT NOT NULL)',
    );
  }

  static Future<void> _createOperatingLedger(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE actual_execution_events (seq INTEGER PRIMARY KEY AUTOINCREMENT, scope TEXT NOT NULL, execution_key TEXT NOT NULL, source_digest TEXT NOT NULL, trading_date TEXT NOT NULL, order_no TEXT NOT NULL, symbol TEXT NOT NULL, exchange TEXT NOT NULL, side TEXT NOT NULL, cumulative_qty INTEGER NOT NULL, cumulative_gross TEXT NOT NULL, delta_qty INTEGER NOT NULL, delta_gross TEXT NOT NULL, strategy_id TEXT, order_id TEXT)',
    );
    await db.execute(
      'CREATE INDEX actual_execution_lookup ON actual_execution_events(scope, execution_key, seq)',
    );
    await db.execute(
      'CREATE TABLE dongpa_operating_checkpoints (scope TEXT NOT NULL, id TEXT NOT NULL, created_at TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope,id))',
    );
    await db.execute(
      'CREATE TABLE dongpa_operating_active (scope TEXT PRIMARY KEY, checkpoint_id TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE dongpa_operating_plans (scope TEXT PRIMARY KEY, checkpoint_id TEXT NOT NULL, created_at TEXT NOT NULL, payload TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE dongpa_operating_order_links (scope TEXT NOT NULL, order_id TEXT NOT NULL, checkpoint_id TEXT NOT NULL, trading_date TEXT NOT NULL, line_id TEXT NOT NULL, plan_payload TEXT NOT NULL, plan_created_at TEXT NOT NULL, PRIMARY KEY(scope,order_id), UNIQUE(scope,trading_date,line_id))',
    );
  }

  static Future<void> _createOrderFunding(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE execution_review_holds (scope TEXT NOT NULL, evidence_key TEXT NOT NULL, first_seen_at TEXT NOT NULL, detail TEXT NOT NULL, PRIMARY KEY(scope, evidence_key))',
    );
    await db.execute(
      'CREATE TABLE order_approvals (scope TEXT NOT NULL, id TEXT NOT NULL, order_id TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope, id), UNIQUE(scope, order_id))',
    );
    await db.execute(
      'CREATE TABLE order_cash_reservations (scope TEXT NOT NULL, order_id TEXT NOT NULL, amount_cents INTEGER NOT NULL CHECK(amount_cents > 0), released INTEGER NOT NULL DEFAULT 0 CHECK(released IN (0,1)), PRIMARY KEY(scope, order_id))',
    );
    await db.execute(
      'CREATE TABLE order_funding_state (scope TEXT PRIMARY KEY, revision INTEGER NOT NULL)',
    );
  }

  static Future<void> _createBrokerObservations(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE broker_observations (scope TEXT NOT NULL, digest TEXT NOT NULL, observed_at TEXT NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(scope, digest))',
    );
    await db.execute(
      'CREATE INDEX broker_observations_time ON broker_observations(scope, observed_at)',
    );
    await db.execute(
      'CREATE TABLE reconciliation_checkpoints (scope TEXT PRIMARY KEY, through_date TEXT NOT NULL)',
    );
  }

  static Future<void> _createOrderJournal(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE order_journal (
        scope TEXT NOT NULL,
        id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        phase TEXT NOT NULL,
        order_no TEXT,
        payload TEXT NOT NULL,
        PRIMARY KEY (scope, id)
      )
    ''');
    await db.execute('''
      CREATE TABLE order_journal_events (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        scope TEXT NOT NULL,
        order_id TEXT NOT NULL,
        payload TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE legacy_order_reviews (
        scope TEXT NOT NULL,
        source_hash TEXT NOT NULL,
        source_payload TEXT NOT NULL,
        selected_ids TEXT NOT NULL,
        reviewed_at TEXT NOT NULL,
        PRIMARY KEY (scope, source_hash)
      )
    ''');
    await db.execute(
      'CREATE INDEX order_journal_time ON order_journal(scope, created_at)',
    );
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE filled_orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        order_no TEXT NOT NULL UNIQUE,
        symbol TEXT NOT NULL,
        exchange TEXT NOT NULL,
        side TEXT NOT NULL,
        order_qty TEXT NOT NULL,
        filled_qty TEXT NOT NULL,
        filled_price TEXT NOT NULL,
        order_time TEXT NOT NULL,
        recorded_at TEXT NOT NULL DEFAULT (datetime('now'))
      )
    ''');

    await db.execute('''
      CREATE TABLE recon_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        checked_at TEXT NOT NULL,
        status TEXT NOT NULL,
        halt_required INTEGER NOT NULL DEFAULT 0,
        issues_json TEXT NOT NULL DEFAULT '[]',
        recorded_at TEXT NOT NULL DEFAULT (datetime('now'))
      )
    ''');

    await db.execute('''
      CREATE TABLE mock_submit_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        recorded_at TEXT NOT NULL,
        strategy_ids_json TEXT NOT NULL,
        result_json TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_filled_orders_symbol ON filled_orders(symbol)',
    );
    await db.execute(
      'CREATE INDEX idx_filled_orders_time ON filled_orders(order_time)',
    );
    await db.execute(
      'CREATE INDEX idx_recon_checked_at ON recon_history(checked_at)',
    );
  }
}
