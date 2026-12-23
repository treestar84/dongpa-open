part of 'dongpa_operating_store.dart';

extension DongpaAutomaticClose on DongpaOperatingStore {
  /// No API call before eligibility: only the next completed day may advance.
  Future<({String scope, String checkpointId, String date})?> closeBasis(
    DongpaConfig config,
  ) async {
    final key = await _scope();
    if (!key.contains(':live:')) {
      throw const BusinessError('실제 일말 확정은 실전 계좌 원장에만 적용합니다.');
    }
    final db = await database();
    return db.transaction((tx) async {
      final parent = await readOperatingCheckpoint(tx, key);
      if (parent == null) throw const BusinessError('실제 회차·잔액을 먼저 확인하세요.');
      await _activeCloseParent(tx, key, parent.id);
      if (parent.payload['configHash'] != operatingDigest(config.toJson())) {
        throw const BusinessError('설정이 바뀌었습니다. 원장을 다시 확인하세요.');
      }
      final date = dateCompact(
        nextTradingDay(
          parseTradingDate(parent.state.asOf),
          NyseCalendarStore.holidays,
        ),
      );
      final completed = dateCompact(lastCompletedOperatingDay(clock()));
      if (date.compareTo(completed) > 0) return null;
      if (parseTradingDate(
            completed,
          ).difference(parseTradingDate(date)).inDays >=
          90) {
        throw const BusinessError('90일 이상 누락된 기간은 사람이 확인해야 합니다.');
      }
      return (scope: key, checkpointId: parent.id, date: date);
    });
  }

  /// Recheck the recent confirmed chain; stop at a human-confirmed baseline.
  Future<List<({String id, String date})>> recentClosedDays() async {
    final key = await _scope();
    return (await database()).transaction((tx) async {
      var point = await readOperatingCheckpoint(tx, key);
      final result = <({String id, String date})>[];
      for (
        var i = 0;
        i < 7 && point != null && point.payload['automaticClose'] is Map;
        i++
      ) {
        result.add((id: point.id, date: point.state.asOf));
        final parentId = (point.payload['automaticClose'] as Map)['parentId'];
        final rows = await tx.query(
          'dongpa_operating_checkpoints',
          where: 'scope = ? AND id = ?',
          whereArgs: [key, parentId],
        );
        if (rows.length != 1) throw const BusinessError('확정 원장의 부모 증거가 없습니다.');
        point = DongpaOperatingCheckpoint(
          id: parentId as String,
          payload:
              jsonDecode(rows.single['payload'] as String)
                  as Map<String, dynamic>,
        );
      }
      return result;
    });
  }

  /// A late correction revokes eligibility; immutable confirmed history stays intact.
  Future<void> verifyClosedCosts({
    required String expectedScope,
    required List<BrokerCostRow> rows,
    String? checkpointId,
  }) async {
    final key = await _scope();
    if (key != expectedScope) throw const BusinessError('비용 재검증 중 계좌가 바뀌었습니다.');
    final changed = await (await database()).transaction((tx) async {
      final pointRows = checkpointId == null
          ? <Map<String, Object?>>[]
          : await tx.query(
              'dongpa_operating_checkpoints',
              where: 'scope = ? AND id = ?',
              whereArgs: [key, checkpointId],
            );
      final parent = checkpointId == null
          ? await readOperatingCheckpoint(tx, key)
          : DongpaOperatingCheckpoint(
              id: checkpointId,
              payload:
                  jsonDecode(pointRows.single['payload'] as String)
                      as Map<String, dynamic>,
            );
      if (parent == null || parent.payload['automaticClose'] is! Map) {
        return false;
      }
      final id = (parent.payload['automaticClose'] as Map)['batchId'];
      final batch = _costBatch(
        (await tx.query(
          'broker_cost_batches',
          where: 'scope = ? AND id = ?',
          whereArgs: [key, id],
        )).single,
        key,
      );
      List<String> canonical(Iterable<Map<String, dynamic>> r) =>
          r.map((j) => jsonEncode(j)).toList()..sort();
      final before = canonical(
        (batch['rows'] as List).map(
          (r) => BrokerCostRow.fromJson(
            Map<String, dynamic>.from(r as Map),
          ).toJson(),
        ),
      );
      final after = canonical(
        rows.map((r) => BrokerCostRow.fromJson(r.toJson()).toJson()),
      );
      if (operatingDigest(before) == operatingDigest(after)) return false;
      await tx.delete(
        'dongpa_operating_active',
        where: 'scope = ?',
        whereArgs: [key],
      );
      return true;
    });
    if (changed) {
      throw const BusinessError('확정 후 비용이 정정되었습니다. 자동 매수를 중단하고 실제 원장을 재확인하세요.');
    }
  }

  Future<void> recordKisPolicyBuySkip({
    required String policyId,
    required String sessionId,
    required bool Function() active,
  }) async {
    final key = await _scope();
    if (!key.startsWith('kis:live:')) {
      throw const BusinessError('KIS 실전 매수 미집행 정책이 아닙니다.');
    }
    await (await database()).transaction((tx) async {
      final parent = await requireCurrentOperatingCheckpoint(tx, key, clock());
      final permission = await tx.query(
        'order_execution_policy_active',
        where: 'scope = ? AND policy_id = ? AND session_id = ?',
        whereArgs: [key, policyId, sessionId],
      );
      final policies = await tx.query(
        'order_execution_policies',
        where: 'scope = ? AND id = ?',
        whereArgs: [key, policyId],
      );
      final plans = await tx.query(
        'dongpa_operating_plans',
        where: 'scope = ? AND checkpoint_id = ?',
        whereArgs: [key, parent.id],
      );
      if (!active() ||
          permission.length != 1 ||
          policies.length != 1 ||
          plans.length != 1) {
        throw const BusinessError('활성 미집행 승인 증거가 없습니다.');
      }
      final policy = OrderExecutionPolicy.fromJson(
        jsonDecode(policies.single['payload'] as String)
            as Map<String, dynamic>,
      );
      final plan =
          jsonDecode(plans.single['payload'] as String) as Map<String, dynamic>;
      final lines = (plan['lines'] as List)
          .map(
            (l) => DongpaOperatingLine.fromJson(
              Map<String, dynamic>.from(l as Map),
            ),
          )
          .toList();
      if (policy.configHash != parent.payload['configHash'] ||
          (plan['date'] as String).compareTo(policy.firstDate) < 0 ||
          (plan['date'] as String).compareTo(policy.lastDate) > 0 ||
          !lines.any((l) => l.side == 'sell')) {
        throw const BusinessError('매도 우선 미집행 조건이 아닙니다.');
      }
      final buys = lines.where((l) => l.side == 'buy').toList();
      if (buys.length != 1 ||
          (await _orders(tx, key)).any(
            (o) =>
                o.tradingDate == plan['date'] &&
                o.symbol == 'SOXL' &&
                o.side == OrderSide.buy,
          )) {
        throw const BusinessError('이미 매수 주문이 있거나 매수 계획이 불명확합니다.');
      }
      if ((plan['skippedLines'] as Map? ?? {}).isNotEmpty) return;
      final planId = await archiveOperatingPlan(
        tx,
        scope: key,
        checkpointId: parent.id,
        payload: plans.single['payload'] as String,
        createdAt: plans.single['created_at'] as String,
      );
      final existing = await tx.query(
        'dongpa_line_dispositions',
        where: 'scope = ? AND trading_date = ? AND line_id = ?',
        whereArgs: [key, plan['date'], buys.single.id],
      );
      if (existing.isNotEmpty) {
        if (existing.single['plan_id'] != planId) {
          throw const BusinessError('미집행한 계획이 바뀌었습니다.');
        }
        return;
      }
      final payload = <String, dynamic>{
        'source': 'kisPolicySuppression',
        'planId': planId,
        'checkpointId': parent.id,
        'date': plan['date'],
        'lineId': buys.single.id,
        'policyId': policyId,
        'at': clock().toUtc().toIso8601String(),
      };
      await tx.insert('dongpa_line_dispositions', {
        'scope': key,
        'id': operatingDigest([key, payload]),
        'checkpoint_id': parent.id,
        'plan_id': planId,
        'trading_date': plan['date'],
        'line_id': buys.single.id,
        'payload': jsonEncode(payload),
      });
      if (!active()) throw const BusinessError('미집행 승인 세션이 중지되었습니다.');
    });
  }

  Future<String> saveCostBatch({
    required String expectedScope,
    required String date,
    required List<BrokerCostRow> rows,
    required DateTime fetchedAt,
    List<BrokerOrderOutcome> outcomes = const [],
  }) async {
    final key = await _scope();
    if (key != expectedScope) throw const BusinessError('비용 조회 중 계좌가 바뀌었습니다.');
    parseTradingDate(date);
    final api = key.startsWith('kis:') ? 'CTOS4001R' : 'ust21100';
    final normalized = rows
        .map((r) => BrokerCostRow.fromJson(r.toJson()))
        .toList();
    if (normalized.any((r) => r.date != date || r.api != api)) {
      throw const BusinessError('비용 API 계좌/거래일이 일치하지 않습니다.');
    }
    final payload = {
      'date': date,
      'at': fetchedAt.toUtc().toIso8601String(),
      'rows': normalized.map((r) => r.toJson()).toList(),
      if (outcomes.isNotEmpty)
        'outcomes': outcomes
            .map((r) => BrokerOrderOutcome.fromJson(r.toJson()).toJson())
            .toList(),
    };
    final id = operatingDigest(payload);
    _costBatch({
      'scope': key,
      'id': id,
      'payload': jsonEncode(payload),
      'trading_date': date,
      'fetched_at': payload['at'],
    }, key);
    await (await database()).insert('broker_cost_batches', {
      'scope': key,
      'id': id,
      'trading_date': date,
      'fetched_at': payload['at'],
      'payload': jsonEncode(payload),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return id;
  }

  /// Inspection evidence only; it never advances reconciliation or operating cursors.
  Future<String> saveVerificationSample({
    required String date,
    required String batchId,
    required BrokerObservation observation,
    required List<FilledOrder> fills,
  }) async {
    final key = await _scope();
    final historical = BrokerObservation(
      fromDate: date,
      toDate: date,
      observedAt: clock(),
      balance: observation.balance,
      fills: fills,
      pending: const [],
    );
    BrokerObservation.fromJson(historical.toJson());
    final payload = {
      'tradingDate': date,
      'costBatchId': batchId,
      'currentAccountObservation': observation.toJson(),
      'historicalFills': historical.toJson()['fills'],
      'capturedAt': clock().toUtc().toIso8601String(),
      'historicalBalanceAvailable': false,
    };
    final id = operatingDigest(payload);
    await (await database()).insert('broker_verification_samples', {
      'scope': key,
      'id': id,
      'payload': jsonEncode(payload),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return id;
  }

  Future<DongpaOperatingCheckpoint> settleFromBroker({
    required String expectedCheckpointId,
    required String batchId,
    required DongpaConfig config,
    required bool Function() active,
    bool previewOnly = false,
  }) async {
    final key = await _scope();
    final now = clock();
    if (!key.contains(':live:')) throw const BusinessError('실전 계좌 원장이 아닙니다.');
    return (await database()).transaction((tx) async {
      if (!active()) throw const BusinessError('일말 확인 세션이 중지되었습니다.');
      final parent = await readOperatingCheckpoint(tx, key);
      if (parent == null) throw const BusinessError('확인 원장이 없습니다.');
      // An already committed close is idempotent, including concurrent workers.
      if (parent.payload['automaticClose'] is Map &&
          (parent.payload['automaticClose'] as Map)['parentId'] ==
              expectedCheckpointId) {
        if ((parent.payload['automaticClose'] as Map)['batchId'] != batchId) {
          throw const BusinessError('이미 정산된 날짜에 다른 비용 증거가 있습니다. 다시 확인하세요.');
        }
        await _activeCloseParent(tx, key, parent.id);
        await requireCurrentOperatingCheckpoint(tx, key, now);
        return parent;
      }
      await _activeCloseParent(tx, key, expectedCheckpointId);
      if (parent.id != expectedCheckpointId ||
          parent.payload['configHash'] != operatingDigest(config.toJson())) {
        throw const BusinessError('확인 원장/설정이 변경되었습니다.');
      }
      final batches = await tx.query(
        'broker_cost_batches',
        where: 'scope = ? AND id = ?',
        whereArgs: [key, batchId],
      );
      if (batches.length != 1) throw const BusinessError('조회한 비용 증거가 없습니다.');
      final batch = _costBatch(batches.single, key);
      final fetchedAt = DateTime.parse(batch['at'] as String);
      if (now.difference(fetchedAt).isNegative ||
          now.difference(fetchedAt) >= const Duration(minutes: 5)) {
        throw const BusinessError('비용 조회가 만료되었습니다.');
      }
      final date = batch['date'] as String;
      if (date.compareTo(dateCompact(lastCompletedOperatingDay(now))) > 0) {
        throw const BusinessError('마감 거래일이 다릅니다.');
      }
      final observationRow = await _latestObservation(tx, key);
      final observation = _observation(observationRow);
      _fresh(observation, now);
      requireResolvedOperatingReservations(observation);
      if (observation.toDate.compareTo(dateCompact(now)) < 0) {
        throw const BusinessError('현재일까지의 전체 계좌 대사가 필요합니다.');
      }
      if (observation.observedAt.isBefore(fetchedAt) ||
          toEt(observation.observedAt).isBefore(toEt(fetchedAt))) {
        throw const BusinessError('비용 조회 후 계좌를 다시 대사하세요.');
      }
      if (!(parent.payload['holdKeys'] as List).toSet().containsAll(
        await _holdKeys(tx, key),
      )) {
        throw const BusinessError('새 회차 검토 보류가 있습니다. 사람이 확인해야 합니다.');
      }
      final historical = await tx.rawQuery(
        'SELECT execution_key, cumulative_qty, cumulative_gross FROM actual_execution_events WHERE scope = ? AND trading_date <= ? AND seq IN (SELECT MAX(seq) FROM actual_execution_events WHERE scope = ? GROUP BY execution_key) ORDER BY execution_key',
        [key, parent.state.asOf, key],
      );
      if (operatingDigest(historical) != parent.payload['executionDigest']) {
        throw const BusinessError('과거 체결이 정정되었습니다. 원장을 재확인하세요.');
      }
      final priorRows = await tx.query(
        'broker_observations',
        where: 'scope = ? AND digest = ?',
        whereArgs: [key, parent.payload['sourceDigest']],
      );
      if (priorRows.length != 1) throw const BusinessError('이전 계좌 증거가 없습니다.');
      final links = await tx.query(
        'dongpa_operating_order_links',
        where: 'scope = ? AND checkpoint_id = ?',
        whereArgs: [key, parent.id],
      );
      final plans = await tx.query(
        'dongpa_operating_plans',
        where: 'scope = ? AND checkpoint_id = ?',
        whereArgs: [key, parent.id],
      );
      final plan = links.isNotEmpty
          ? jsonDecode(links.first['plan_payload'] as String)
                as Map<String, dynamic>
          : plans.isNotEmpty
          ? jsonDecode(plans.single['payload'] as String)
                as Map<String, dynamic>
          : throw const BusinessError('보존된 일일 계획이 없습니다.');
      _validatePlanSkips(
        plan,
        key,
        parent.payload['configHash'] as String,
        await tx.query('order_execution_policies'),
      );
      final dispositionRows = await tx.query(
        'dongpa_line_dispositions',
        where: 'scope = ? AND checkpoint_id = ?',
        whereArgs: [key, parent.id],
      );
      final dispositions = <Map<String, dynamic>>[];
      for (final row in dispositionRows) {
        final archive = (await tx.query(
          'dongpa_plan_archive',
          where: 'scope = ? AND id = ?',
          whereArgs: [key, row['plan_id']],
        )).single;
        if (operatingDigest(jsonDecode(archive['payload'] as String)) !=
            operatingDigest(plan)) {
          throw const BusinessError('미집행 증거가 다른 계획을 참조합니다.');
        }
        dispositions.add(
          validateLineDisposition(
            row,
            archive,
            policies: await tx.query('order_execution_policies'),
            configHash: parent.payload['configHash'] as String,
          ),
        );
      }
      final cashBatch = await _cashMovementBatch(tx, key, parent.id);
      final settlement = _calculateAutomaticClose(
        parent,
        config,
        plan,
        await _orders(tx, key),
        links,
        observation,
        _observation(priorRows.single),
        batch,
        dispositions: dispositions,
        cashMovements: cashBatch,
      );
      final payload = <String, dynamic>{
        'state': settlement.ledger.state.toJson(),
        'config': config.toJson(),
        'configHash': operatingDigest(config.toJson()),
        'sourceDigest': observationRow['digest'],
        'accountDigest': operatingAccountDigest(observation),
        'executionDigest': await _executionDigest(tx, key),
        'at': now.toUtc().toIso8601String(),
        'holdKeys': await _holdKeys(tx, key),
        'fillKeys': observation.fills.map(reconcileKeyForFill).toList(),
        'ledger': settlement.ledger.toJson(),
        'verifiedRenewalHistory':
            parent.state.completedDays == 0 ||
            parent.payload['verifiedRenewalHistory'] == true,
        'automaticClose': {
          'parentId': parent.id,
          'batchId': batchId,
          'plan': plan,
          'settlement': settlement.toJson(),
          if (dispositionRows.isNotEmpty)
            'dispositionIds': dispositionRows.map((r) => r['id']).toList(),
          if (cashBatch != null) 'cashMovementBatchId': cashBatch['id'],
        },
      };
      if (!active()) throw const BusinessError('일말 확인 세션이 중지되었습니다.');
      final id = operatingDigest(payload);
      if (previewOnly) {
        return DongpaOperatingCheckpoint(id: id, payload: payload);
      }
      for (final terminal in (batch['outcomes'] as List? ?? []).map(
        (j) => BrokerOrderOutcome.fromJson(Map<String, dynamic>.from(j as Map)),
      )) {
        final order = (await _orders(tx, key)).singleWhere(
          (o) =>
              o.orderNo == terminal.orderNo &&
              o.tradingDate == date &&
              o.side.name == terminal.side,
        );
        final phase = OrderPhase.values.byName(terminal.status);
        if (order.phase != phase) {
          final updated = order.transition(
            phase,
            now,
            note: '[종료 API] ${terminal.api}: ${terminal.evidence}',
          );
          final encoded = jsonEncode(trackedOrderToJson(updated));
          await tx.update(
            'order_journal',
            {'phase': phase.name, 'payload': encoded},
            where: 'scope = ? AND id = ?',
            whereArgs: [key, order.id],
          );
          await tx.insert('order_journal_events', {
            'scope': key,
            'order_id': order.id,
            'payload': encoded,
          });
        }
      }
      await tx.insert('dongpa_operating_checkpoints', {
        'scope': key,
        'id': id,
        'created_at': payload['at'],
        'payload': jsonEncode(payload),
      });
      await tx.insert('dongpa_operating_active', {
        'scope': key,
        'checkpoint_id': id,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      for (final link in links) {
        await tx.update(
          'order_cash_reservations',
          {'released': 1},
          where: 'scope = ? AND order_id = ?',
          whereArgs: [key, link['order_id']],
        );
      }
      await tx.rawUpdate(
        'UPDATE order_funding_state SET revision = revision + 1 WHERE scope = ?',
        [key],
      );
      await tx.delete(
        'dongpa_operating_plans',
        where: 'scope = ?',
        whereArgs: [key],
      );
      if (!active()) throw const BusinessError('정산 저장 중 세션이 중지되었습니다.');
      return DongpaOperatingCheckpoint(id: id, payload: payload);
    });
  }
}

Future<void> _activeCloseParent(
  DatabaseExecutor db,
  String scope,
  String id,
) async {
  final active = await db.query(
    'dongpa_operating_active',
    where: 'scope = ?',
    whereArgs: [scope],
  );
  if (active.length != 1 || active.single['checkpoint_id'] != id) {
    throw const BusinessError('활성 원장이 다르거나 복원되었습니다. 사람이 재확인하세요.');
  }
}

BrokerObservation _observation(Map row) => BrokerObservation.fromJson(
  jsonDecode(row['payload'] as String) as Map<String, dynamic>,
);
Map<String, dynamic> _costBatch(Map row, String scope) {
  final p = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
  final at = DateTime.parse(p['at'] as String);
  parseTradingDate(p['date'] as String);
  if (!RegExp(r'^(kis|kiwoom):(live|mock):[a-f0-9]{64}$').hasMatch(scope) ||
      row['scope'] != scope ||
      operatingDigest(p) != row['id'] ||
      row['trading_date'] != p['date'] ||
      row['fetched_at'] != at.toUtc().toIso8601String()) {
    throw const FormatException('비용 API 증거 오류');
  }
  for (final item in p['rows'] as List) {
    final r = BrokerCostRow.fromJson(Map<String, dynamic>.from(item as Map));
    if (r.date != p['date'] ||
        r.api != (scope.startsWith('kis:') ? 'CTOS4001R' : 'ust21100')) {
      throw const FormatException('비용 API 범위 오류');
    }
  }
  final outcomes = (p['outcomes'] as List? ?? [])
      .map(
        (j) => BrokerOrderOutcome.fromJson(Map<String, dynamic>.from(j as Map)),
      )
      .toList();
  if (outcomes.any(
        (o) =>
            o.date != p['date'] ||
            o.api != (scope.startsWith('kis:') ? 'TTTS3035R' : 'ust21180'),
      ) ||
      outcomes.map((o) => '${o.orderNo}:${o.side}').toSet().length !=
          outcomes.length) {
    throw const FormatException('종료 API 범위/중복 오류');
  }
  return p;
}

DongpaLedger _openingLedger(DongpaOperatingCheckpoint parent) {
  if (parent.payload['ledger'] is Map) {
    return DongpaLedger.fromJson(
      Map<String, dynamic>.from(parent.payload['ledger'] as Map),
    );
  }
  if (parent.state.completedDays > 0 && parent.state.holdingQty == 0) {
    throw const BusinessError('과거 보유/시즌 이력이 불명확합니다. 회차를 확인하세요.');
  }
  return DongpaLedger(
    state: parent.state,
    realizedHistory: const [],
    withdrawalRenewals: 0,
    hasEverHeld: parent.state.holdingQty > 0,
  );
}

DongpaDaySettlement _calculateAutomaticClose(
  DongpaOperatingCheckpoint parent,
  DongpaConfig config,
  Map<String, dynamic> plan,
  List<TrackedOrder> orders,
  List<Map<String, Object?>> links,
  BrokerObservation current,
  BrokerObservation prior,
  Map<String, dynamic> batch, {
  List<Map<String, dynamic>> dispositions = const [],
  Map<String, dynamic>? cashMovements,
}) {
  final date = batch['date'] as String;
  if (plan['date'] != date ||
      plan['marketDataDigest'] is! String ||
      (plan['marketDataDigest'] as String).isEmpty ||
      current.fromDate.compareTo(date) > 0 ||
      current.toDate.compareTo(date) < 0 ||
      current.pending.isNotEmpty ||
      toEt(
        current.observedAt,
      ).isBefore(toEt(DateTime.parse(batch['at'] as String)))) {
    throw const BusinessError('일일 계획·마감 계좌 조회·미체결을 확인하세요.');
  }
  final mode = DongpaMode.values.byName(plan['mode'] as String);
  final skips = Map<String, dynamic>.from(plan['skippedLines'] as Map? ?? {});
  for (final d in dispositions) {
    if (skips.containsKey(d['lineId']) || d['date'] != date) {
      throw const BusinessError('중복 또는 다른 거래일의 미집행 증거입니다.');
    }
    skips[d['lineId'] as String] = d['source'] == 'kisPolicySuppression'
        ? {'reason': 'kis_same_day_opposite', 'policyId': d['policyId']}
        : {
            'reason': 'user_confirmed_not_submitted',
            'evidenceId': operatingDigest(d),
          };
  }
  final lines = buildDongpaOperatingPlan(
    state: parent.state,
    config: config,
    tradingDate: date,
    previousClose: (plan['previousClose'] as num).toDouble(),
    mode: mode,
    holidays: NyseCalendarStore.holidays,
  );
  if (operatingDigest(lines.map((l) => l.toJson()).toList()) !=
          operatingDigest(plan['lines']) ||
      links.length + skips.length != lines.length ||
      links.any(
        (l) =>
            l['trading_date'] != date ||
            operatingDigest(jsonDecode(l['plan_payload'] as String)) !=
                operatingDigest(plan),
      )) {
    throw const BusinessError('계획에 대응하는 모든 주문 종료 증거가 필요합니다.');
  }
  final linkedIds = links.map((l) => l['order_id']).toSet();
  final outcomes = (batch['outcomes'] as List? ?? [])
      .map(
        (j) => BrokerOrderOutcome.fromJson(Map<String, dynamic>.from(j as Map)),
      )
      .toList();
  bool terminated(TrackedOrder o) => outcomes.any(
    (r) =>
        r.orderNo == o.orderNo &&
        r.date == o.tradingDate &&
        r.side == o.side.name &&
        r.qty == o.qty &&
        settlementMoney(r.price) == settlementMoney(o.price.toString()),
  );
  if (orders.any(
    (o) =>
        o.phase == OrderPhase.partiallyFilled ||
        (o.phase == OrderPhase.submitted &&
            !(linkedIds.contains(o.id) && terminated(o))) ||
        (o.tradingDate.compareTo(parent.state.asOf) > 0 &&
            !linkedIds.contains(o.id)),
  )) {
    throw const BusinessError('미종결 또는 다른 전략 주문이 있습니다.');
  }
  final fills = current.fills
      .where((f) => f.tradingDate!.compareTo(parent.state.asOf) > 0)
      .toList();
  if (fills.length > lines.length || fills.any((f) => f.tradingDate != date)) {
    throw const BusinessError('외부·부분 체결 또는 누락된 종료 내역이 있습니다.');
  }
  final rows = (batch['rows'] as List)
      .map((j) => BrokerCostRow.fromJson(Map<String, dynamic>.from(j as Map)))
      .toList();
  final matchedCosts = matchBrokerCosts(fills, rows);
  final usedOutcomes = <BrokerOrderOutcome>{};
  if (skips.isNotEmpty &&
      (skips.keys.any((id) => !lines.any((l) => l.id == id)) ||
          skips.values.any(
            (v) =>
                v is! Map ||
                !const {
                  'kis_same_day_opposite',
                  'user_confirmed_not_submitted',
                }.contains(v['reason']) ||
                (v['reason'] == 'kis_same_day_opposite' &&
                    (v['policyId'] is! String ||
                        !lines.any((l) => l.side == 'sell'))) ||
                (v['reason'] == 'user_confirmed_not_submitted' &&
                    v['evidenceId'] is! String),
          ) ||
          orders.any(
            (o) =>
                o.tradingDate == date &&
                o.symbol == 'SOXL' &&
                lines.any(
                  (l) => skips.containsKey(l.id) && l.side == o.side.name,
                ),
          ))) {
    throw const BusinessError('미집행 증거와 실제 주문 내역이 다릅니다.');
  }
  if (skips.entries.any(
    (e) =>
        e.value['reason'] == 'kis_same_day_opposite' &&
        !lines.any((l) => l.id == e.key && l.side == 'buy'),
  )) {
    throw const BusinessError('KIS 정책 미집행은 매수에만 적용합니다.');
  }
  final statements = <ExecutionStatement>[];
  for (final line in lines) {
    if (skips.containsKey(line.id)) {
      final user = skips[line.id]['reason'] == 'user_confirmed_not_submitted';
      final factId = user
          ? 'not-submitted:${skips[line.id]['evidenceId']}'
          : 'policy-skip:${line.id}';
      statements.add(
        ExecutionStatement(
          orderId: factId,
          lineId: line.id,
          date: date,
          side: line.side,
          orderedQty: line.qty,
          filledQty: 0,
          grossUsd: '0',
          status: user ? ExecutionStatus.notSubmitted : ExecutionStatus.skipped,
          costs: ExecutionCosts(
            orderId: factId,
            date: date,
            filledQty: 0,
            grossUsd: '0',
            commissionUsd: '0',
            secUsd: '0',
            otherUsd: '0',
            source: user
                ? ExecutionCostSource.userNoExecution
                : ExecutionCostSource.policyNoExecution,
            evidence: user
                ? 'userConfirmedNotSubmitted:${skips[line.id]['evidenceId']}'
                : 'kis_same_day_opposite:${skips[line.id]['policyId']}',
          ),
        ),
      );
      continue;
    }
    final link = links.where((l) => l['line_id'] == line.id).single;
    final order = orders.where((o) => o.id == link['order_id']).single;
    if ((order.phase != OrderPhase.filled && !terminated(order)) ||
        order.strategyId != 'dongpa_soxl' ||
        order.symbol != 'SOXL' ||
        order.exchange != 'AMEX' ||
        order.tradingDate != date ||
        order.qty != line.qty ||
        order.side.name != line.side ||
        order.price != line.price ||
        order.method != line.method) {
      throw const BusinessError('계획과 전량 체결 주문이 일치하지 않습니다.');
    }
    final matches = fills
        .where(
          (f) =>
              f.orderNo == order.orderNo &&
              f.symbol == 'SOXL' &&
              f.exchange == 'AMEX' &&
              f.side == line.side,
        )
        .toList();
    if (matches.isEmpty &&
        terminated(order) &&
        order.phase != OrderPhase.partiallyFilled &&
        order.phase != OrderPhase.filled) {
      final terminal = outcomes.singleWhere(
        (r) => r.orderNo == order.orderNo && r.side == order.side.name,
      );
      usedOutcomes.add(terminal);
      statements.add(
        ExecutionStatement(
          orderId: order.id,
          lineId: line.id,
          date: date,
          side: line.side,
          orderedQty: line.qty,
          filledQty: 0,
          grossUsd: '0',
          status: terminal.status == 'rejected'
              ? ExecutionStatus.rejected
              : ExecutionStatus.expired,
          costs: ExecutionCosts.aggregate(
            orderId: order.id,
            date: date,
            filledQty: 0,
            grossUsd: '0',
            evidence: '${terminal.api}:${terminal.orderNo}:${terminal.status}',
            components: const {'confirmedZeroFill': '0'},
          ),
        ),
      );
      continue;
    }
    if (matches.length != 1 || terminated(order)) {
      throw const BusinessError('주문 종료 증거와 체결 내역이 모순됩니다.');
    }
    final fill = matches.single,
        cost = matchedCosts[fills.indexOf(matches.single)];
    if (double.parse(fill.filledQty) != line.qty ||
        double.parse(fill.ordQty) != line.qty ||
        cost.qty != line.qty ||
        Decimal.parse(fill.filledPrice.toString()) *
                Decimal.fromInt(line.qty) !=
            settlementMoney(cost.grossUsd)) {
      throw const BusinessError('비용 명세와 체결 대금/수량이 다릅니다.');
    }
    statements.add(
      ExecutionStatement(
        orderId: order.id,
        lineId: line.id,
        date: date,
        side: line.side,
        orderedQty: line.qty,
        filledQty: line.qty,
        grossUsd: cost.grossUsd,
        status: ExecutionStatus.filled,
        costs: ExecutionCosts.aggregate(
          orderId: order.id,
          date: date,
          filledQty: line.qty,
          grossUsd: cost.grossUsd,
          evidence: '${cost.api}:${cost.reference}',
          components: cost.components,
        ),
      ),
    );
  }
  if (usedOutcomes.length != outcomes.length) {
    throw const BusinessError('계획 밖의 종료 주문이 있습니다.');
  }
  List<List<Object?>> otherPositions(BrokerObservation o) =>
      o.balance.positions
          .where((p) => p.symbol != 'SOXL')
          .map(
            (p) => <Object?>[
              p.symbol,
              p.exchange,
              p.currency,
              p.qty,
              p.avgPrice,
            ],
          )
          .toList()
        ..sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
  if (operatingDigest(otherPositions(current)) !=
      operatingDigest(otherPositions(prior))) {
    throw const BusinessError('다른 자산의 수량/원가가 바뀌었습니다.');
  }
  final positions = current.balance.positions
      .where((p) => p.symbol == 'SOXL')
      .toList();
  if (positions.any((p) => p.exchange != 'AMEX' || p.currency != 'USD')) {
    throw const BusinessError('SOXL 거래소·통화가 다릅니다.');
  }
  if (!prior.balance.cashUsdVerified || !current.balance.cashUsdVerified) {
    throw const BusinessError('USD 예수금이 미확인입니다. 실제 현금을 조회한 뒤 일말을 확정하세요.');
  }
  final outside = _outsideAfterMovements(parent, prior, current, cashMovements);
  final closing = settlementMoney(current.balance.cashUsd.toString()) - outside;
  return settleDongpaDay(
    opening: _openingLedger(parent),
    config: config,
    date: date,
    mode: mode,
    lines: lines,
    statements: statements,
    verifiedRenewalHistory:
        parent.state.completedDays == 0 ||
        parent.payload['verifiedRenewalHistory'] == true,
    closingCashUsd: closing.toString(),
    closingQty: positions.fold(
      0,
      (sum, p) => sum + double.parse(p.qty).toInt(),
    ),
  );
}

/// Backup must reproduce every automatic checkpoint from its immutable sources.
void validateAutomaticCloseBackup(Map<String, dynamic> snapshot) {
  for (final raw in snapshot['costBatches'] as List) {
    _costBatch(raw as Map, raw['scope'] as String);
  }
  for (final raw in snapshot['operatingCheckpoints'] as List) {
    final p = jsonDecode(raw['payload'] as String) as Map<String, dynamic>;
    if (p['automaticClose'] is! Map) {
      if (p['verifiedRenewalHistory'] == true) {
        throw const FormatException('확인 원장의 갱신 이력 출처가 없습니다.');
      }
      continue;
    }
    final auto = p['automaticClose'] as Map, scope = raw['scope'];
    _validatePlanSkips(
      Map<String, dynamic>.from(auto['plan'] as Map),
      scope as String,
      p['configHash'] as String,
      snapshot['executionPolicies'] as List? ?? [],
    );
    final parentRow = (snapshot['operatingCheckpoints'] as List)
        .where((r) => r['scope'] == scope && r['id'] == auto['parentId'])
        .single;
    final parent = DongpaOperatingCheckpoint(
      id: parentRow['id'] as String,
      payload:
          jsonDecode(parentRow['payload'] as String) as Map<String, dynamic>,
    );
    final batch = (snapshot['costBatches'] as List)
        .where((r) => r['scope'] == scope && r['id'] == auto['batchId'])
        .single;
    final current = (snapshot['observations'] as List)
        .where((r) => r['scope'] == scope && r['digest'] == p['sourceDigest'])
        .single;
    final prior = (snapshot['observations'] as List)
        .where(
          (r) =>
              r['scope'] == scope &&
              r['digest'] == parent.payload['sourceDigest'],
        )
        .single;
    final orders = (snapshot['orders'] as List)
        .where((r) => r['scope'] == scope)
        .map(
          (r) => trackedOrderFromJson(
            jsonDecode(r['payload'] as String) as Map<String, dynamic>,
          ),
        )
        .where(
          (o) => o.tradingDate.compareTo(p['state']['asOf'] as String) <= 0,
        )
        .toList();
    final result = _calculateAutomaticClose(
      parent,
      DongpaConfig.fromJson(Map<String, dynamic>.from(p['config'] as Map)),
      Map<String, dynamic>.from(auto['plan'] as Map),
      orders,
      (snapshot['operatingLinks'] as List)
          .where((r) => r['scope'] == scope && r['checkpoint_id'] == parent.id)
          .map((r) => Map<String, Object?>.from(r as Map))
          .toList(),
      _observation(current as Map),
      _observation(prior as Map),
      _costBatch(batch as Map, scope),
      cashMovements: auto['cashMovementBatchId'] == null
          ? null
          : (() {
              final row = (snapshot['cashMovementBatches'] as List).singleWhere(
                (r) =>
                    r['scope'] == scope &&
                    r['id'] == auto['cashMovementBatchId'] &&
                    r['checkpoint_id'] == parent.id,
              );
              return jsonDecode(row['payload'] as String)
                  as Map<String, dynamic>;
            })(),
      dispositions: (auto['dispositionIds'] as List? ?? []).map((id) {
        final row = (snapshot['lineDispositions'] as List? ?? []).singleWhere(
          (r) => r['scope'] == scope && r['id'] == id,
        );
        final archive = (snapshot['planArchive'] as List? ?? []).singleWhere(
          (r) => r['scope'] == scope && r['id'] == row['plan_id'],
        );
        if (row['checkpoint_id'] != parent.id ||
            operatingDigest(jsonDecode(archive['payload'] as String)) !=
                operatingDigest(auto['plan'])) {
          throw const StorageError('확정 일말의 미집행 참조가 다릅니다.');
        }
        return validateLineDisposition(
          row as Map,
          archive as Map,
          policies: snapshot['executionPolicies'] as List? ?? [],
          configHash: parent.payload['configHash'] as String,
        );
      }).toList(),
    );
    if (operatingDigest(result.toJson()) !=
            operatingDigest(auto['settlement']) ||
        operatingDigest(result.ledger.toJson()) !=
            operatingDigest(p['ledger']) ||
        operatingDigest(result.ledger.state.toJson()) !=
            operatingDigest(p['state']) ||
        p['configHash'] != parent.payload['configHash'] ||
        p['verifiedRenewalHistory'] !=
            (parent.state.completedDays == 0 ||
                parent.payload['verifiedRenewalHistory'] == true)) {
      throw const FormatException('자동 일말 원장 재계산 결과가 다릅니다.');
    }
  }
}

void _validatePlanSkips(
  Map<String, dynamic> plan,
  String scope,
  String configHash,
  List policies,
) {
  for (final skip in (plan['skippedLines'] as Map? ?? {}).values) {
    if (!scope.startsWith('kis:live:')) {
      throw const FormatException('KIS 계좌 미집행 정책이 아닙니다.');
    }
    final row = policies
        .where((r) => r['scope'] == scope && r['id'] == skip['policyId'])
        .single;
    final j = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    final p = OrderExecutionPolicy.fromJson(j);
    if (operatingDigest(j) != skip['policyId'] ||
        p.scope != scope ||
        p.configHash != configHash ||
        (plan['date'] as String).compareTo(p.firstDate) < 0 ||
        (plan['date'] as String).compareTo(p.lastDate) > 0) {
      throw const FormatException('미집행 승인 범위 불일치');
    }
  }
}
