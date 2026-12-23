part of 'dongpa_operating_store.dart';

extension DongpaLineDispositions on DongpaOperatingStore {
  /// Preflight for explicitly reviewed offline days. No assumption that an
  /// empty app journal means an empty brokerage account.
  Future<void> verifyUnsubmittedRecoveryPeriod({
    required String expectedCheckpointId,
    required String throughDate,
  }) async {
    final key = await _scope();
    if (!key.contains(':live:')) {
      throw const BusinessError('실제 원장 복구는 실전 계좌에만 적용합니다.');
    }
    parseTradingDate(throughDate);
    await (await database()).transaction((tx) async {
      final point = await requireCurrentOperatingCheckpoint(tx, key, clock());
      if (point.id != expectedCheckpointId) {
        throw const BusinessError('복구 중 원장이 바뀌었습니다.');
      }
      final observation = _observation(await _latestObservation(tx, key));
      if (throughDate.compareTo(point.state.asOf) <= 0 ||
          throughDate.compareTo(
                dateCompact(lastCompletedOperatingDay(clock())),
              ) >
              0 ||
          observation.fromDate.compareTo(point.state.asOf) > 0 ||
          observation.toDate.compareTo(throughDate) < 0 ||
          observation.pending.isNotEmpty ||
          observation.fills.any(
            (f) => f.tradingDate!.compareTo(point.state.asOf) > 0,
          ) ||
          (await _orders(
            tx,
            key,
          )).any((o) => o.tradingDate.compareTo(point.state.asOf) > 0) ||
          (await tx.query(
            'actual_execution_events',
            where: 'scope = ? AND trading_date > ?',
            whereArgs: [key, point.state.asOf],
          )).isNotEmpty ||
          observation.reservations.any(
            (r) =>
                !r.cancelledBeforeForwarding &&
                (r.actualOrderDate == null ||
                    r.actualOrderDate!.compareTo(point.state.asOf) > 0),
          )) {
        throw const BusinessError(
          '누락 기간의 주문·체결·예약 또는 조회 공백이 있습니다. 무거래 복구로 처리할 수 없습니다. 실제 회차·잔액을 확인하세요.',
        );
      }
    });
  }

  /// Attests a user's decision, not a broker cancellation. Final no-execution
  /// checks are repeated after close against full fills/costs/account evidence.
  Future<String> confirmBuyNotSubmitted({
    required String expectedCheckpointId,
    required String expectedPlanId,
    required bool brokerHistoryChecked,
  }) => _confirmNotSubmitted(
    expectedCheckpointId: expectedCheckpointId,
    expectedPlanId: expectedPlanId,
    brokerHistoryChecked: brokerHistoryChecked,
  );

  Future<String> confirmSellNotSubmitted({
    required String expectedCheckpointId,
    required String expectedPlanId,
    required String lineId,
    required bool brokerHistoryChecked,
  }) => _confirmNotSubmitted(
    expectedCheckpointId: expectedCheckpointId,
    expectedPlanId: expectedPlanId,
    brokerHistoryChecked: brokerHistoryChecked,
    sellLineId: lineId,
  );

  Future<String> _confirmNotSubmitted({
    required String expectedCheckpointId,
    required String expectedPlanId,
    required bool brokerHistoryChecked,
    String? sellLineId,
  }) async {
    if (!brokerHistoryChecked) {
      throw const BusinessError('증권사 주문·체결 내역을 먼저 확인하세요.');
    }
    final key = await _scope();
    if (!key.contains(':live:')) {
      throw const BusinessError('실제 원장 미매수 확인은 실전 계좌에만 적용합니다.');
    }
    return (await database()).transaction((tx) async {
      final parent = await readOperatingCheckpoint(tx, key);
      if (parent?.id != expectedCheckpointId) {
        throw const BusinessError('확인 중 실제 원장이 바뀌었습니다.');
      }
      await _activeCloseParent(tx, key, expectedCheckpointId);
      final rows = await tx.query(
        'dongpa_plan_archive',
        where: 'scope = ? AND id = ? AND checkpoint_id = ?',
        whereArgs: [key, expectedPlanId, expectedCheckpointId],
      );
      if (rows.length != 1) throw const BusinessError('보존된 주문 계획이 없습니다.');
      final plan =
          jsonDecode(rows.single['payload'] as String) as Map<String, dynamic>;
      if (operatingPlanId(
            key,
            expectedCheckpointId,
            rows.single['payload'] as String,
          ) !=
          expectedPlanId) {
        throw const StorageError('보존 계획의 해시가 다릅니다.');
      }
      final buys = (plan['lines'] as List)
          .map(
            (j) => DongpaOperatingLine.fromJson(
              Map<String, dynamic>.from(j as Map),
            ),
          )
          .where(
            (l) => sellLineId == null
                ? l.side == 'buy'
                : l.side == 'sell' && l.id == sellLineId,
          )
          .toList();
      if (buys.length != 1 || (plan['skippedLines'] as Map? ?? {}).isNotEmpty) {
        throw const BusinessError('미매수 확인할 단일 매수 계획이 없거나 이미 정책 미집행입니다.');
      }
      final date = plan['date'] as String;
      if (date.compareTo(
            dateCompact(
              nextTradingDay(
                parseTradingDate(parent!.state.asOf),
                NyseCalendarStore.holidays,
              ),
            ),
          ) !=
          0) {
        throw const BusinessError('부모 원장의 다음 거래일 계획이 아닙니다.');
      }
      final observation = _observation(await _latestObservation(tx, key));
      _fresh(observation, clock());
      requireResolvedOperatingReservations(observation);
      final side = buys.single.side;
      if (observation.fromDate.compareTo(date) > 0 ||
          observation.toDate.compareTo(date) < 0 ||
          observation.fills.any(
            (f) =>
                f.symbol == 'SOXL' && f.side == side && f.tradingDate == date,
          ) ||
          observation.pending.any(
            (p) => p.symbol == 'SOXL' && p.side == side,
          ) ||
          (await _orders(tx, key)).any(
            (o) =>
                o.symbol == 'SOXL' &&
                o.side.name == side &&
                o.tradingDate == date,
          ) ||
          (await tx.query(
            'actual_execution_events',
            where: 'scope = ? AND trading_date = ? AND symbol = ? AND side = ?',
            whereArgs: [key, date, 'SOXL', side],
          )).isNotEmpty) {
        throw const BusinessError(
          '매수 접수·불명 의도·미체결·체결이 있거나 전체 기간 조회가 부족합니다. 단순 미매수로 처리할 수 없습니다.',
        );
      }
      final links = await tx.query(
        'dongpa_operating_order_links',
        where: 'scope = ? AND checkpoint_id = ?',
        whereArgs: [key, expectedCheckpointId],
      );
      if (links.any(
        (r) =>
            r['line_id'] == buys.single.id ||
            operatingPlanId(
                  key,
                  expectedCheckpointId,
                  r['plan_payload'] as String,
                ) !=
                expectedPlanId,
      )) {
        throw const BusinessError('기존 제출 주문과 미매수 계획이 다릅니다.');
      }
      final existing = await tx.query(
        'dongpa_line_dispositions',
        where: 'scope = ? AND trading_date = ? AND line_id = ?',
        whereArgs: [key, date, buys.single.id],
      );
      if (existing.isNotEmpty) {
        if (existing.single['plan_id'] != expectedPlanId) {
          throw const BusinessError('이미 다른 계획으로 미매수를 확인했습니다.');
        }
        return existing.single['id'] as String;
      }
      final payload = <String, dynamic>{
        'source': 'userConfirmedNotSubmitted',
        'planId': expectedPlanId,
        'checkpointId': expectedCheckpointId,
        'date': date,
        'lineId': buys.single.id,
        'at': clock().toUtc().toIso8601String(),
      };
      final id = operatingDigest([key, payload]);
      await tx.insert('dongpa_line_dispositions', {
        'scope': key,
        'id': id,
        'checkpoint_id': expectedCheckpointId,
        'plan_id': expectedPlanId,
        'trading_date': date,
        'line_id': buys.single.id,
        'payload': jsonEncode(payload),
      });
      // The row itself is an immutable financial audit fact. No fake order,
      // execution or lot is inserted and no submission permission is granted.
      return id;
    });
  }

  Future<
    ({
      String id,
      String checkpointId,
      Map<String, dynamic> plan,
      String? dispositionSource,
      List<String> unsubmittedLineIds,
    })?
  >
  pendingArchivedPlan() async {
    final key = await _scope();
    final db = await database();
    final point = await readOperatingCheckpoint(db, key);
    if (point == null) return null;
    final links = await db.query(
      'dongpa_operating_order_links',
      where: 'scope = ? AND checkpoint_id = ?',
      whereArgs: [key, point.id],
    );
    final rows = await db.query(
      'dongpa_plan_archive',
      where: 'scope = ? AND checkpoint_id = ?',
      whereArgs: [key, point.id],
      orderBy: 'created_at DESC, rowid DESC',
    );
    if (rows.isEmpty) return null;
    final row = links.isEmpty
        ? rows.first
        : rows.singleWhere(
            (r) =>
                r['id'] ==
                operatingPlanId(
                  key,
                  point.id,
                  links.first['plan_payload'] as String,
                ),
          );
    final disposition = await db.query(
      'dongpa_line_dispositions',
      where: 'scope = ? AND checkpoint_id = ?',
      whereArgs: [key, point.id],
    );
    return (
      id: row['id'] as String,
      checkpointId: point.id,
      plan: jsonDecode(row['payload'] as String) as Map<String, dynamic>,
      unsubmittedLineIds: disposition
          .map((r) => r['line_id'] as String)
          .toList(),
      dispositionSource:
          !disposition.any((r) => (r['line_id'] as String).startsWith('buy:'))
          ? null
          : (jsonDecode(
                      disposition.firstWhere(
                            (r) => (r['line_id'] as String).startsWith('buy:'),
                          )['payload']
                          as String,
                    )
                    as Map)['source']
                as String,
    );
  }
}

Map<String, dynamic> validateLineDisposition(
  Map row,
  Map planRow, {
  List policies = const [],
  String? configHash,
}) {
  final p = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
  final plan = jsonDecode(planRow['payload'] as String) as Map<String, dynamic>;
  if (!const {
        'userConfirmedNotSubmitted',
        'kisPolicySuppression',
      }.contains(p['source']) ||
      !RegExp(
        r'^(kis|kiwoom):live:[a-f0-9]{64}$',
      ).hasMatch(row['scope'] as String) ||
      operatingDigest([row['scope'], p]) != row['id'] ||
      row['scope'] != planRow['scope'] ||
      row['plan_id'] != planRow['id'] ||
      row['checkpoint_id'] != planRow['checkpoint_id'] ||
      p['checkpointId'] != row['checkpoint_id'] ||
      p['planId'] != row['plan_id'] ||
      p['date'] != row['trading_date'] ||
      plan['date'] != p['date'] ||
      p['lineId'] != row['line_id'] ||
      (p['source'] == 'kisPolicySuppression' &&
          p['lineId'] != 'buy:${p['date']}') ||
      DateTime.tryParse(p['at'] as String) == null ||
      !(plan['lines'] as List).any((l) => l['id'] == p['lineId']) ||
      (plan['skippedLines'] as Map? ?? {}).isNotEmpty) {
    throw const StorageError('실제 미매수 증거의 범위·계획·해시가 다릅니다.');
  }
  if (p['source'] == 'kisPolicySuppression') {
    if (configHash == null) throw const StorageError('미집행의 원장 설정 근거가 없습니다.');
    _validatePlanSkips(
      {
        ...plan,
        'skippedLines': {
          p['lineId']: {
            'reason': 'kis_same_day_opposite',
            'policyId': p['policyId'],
          },
        },
      },
      row['scope'] as String,
      configHash,
      policies,
    );
    if (!(plan['lines'] as List).any((l) => l['side'] == 'sell')) {
      throw const StorageError('매도 우선 근거가 없습니다.');
    }
  }
  return p;
}

void validateOperatingEvidenceBackup(Map<String, dynamic> snapshot) {
  final archives = snapshot['planArchive'] as List;
  final dispositions = snapshot['lineDispositions'] as List;
  final archiveKeys = <String>{}, dispositionKeys = <String>{};
  for (final raw in archives) {
    final row = raw as Map;
    if (!archiveKeys.add('${row['scope']}:${row['id']}') ||
        !RegExp(
          r'^(kis|kiwoom):(live|mock|paper):[a-f0-9]{64}$',
        ).hasMatch(row['scope'] as String) ||
        operatingPlanId(
              row['scope'] as String,
              row['checkpoint_id'] as String,
              row['payload'] as String,
            ) !=
            row['id'] ||
        DateTime.tryParse(row['created_at'] as String) == null) {
      throw const StorageError('중복 또는 손상된 불변 계획 백업입니다.');
    }
    final parentRow = (snapshot['operatingCheckpoints'] as List).singleWhere(
      (r) => r['scope'] == row['scope'] && r['id'] == row['checkpoint_id'],
    );
    final parent =
        jsonDecode(parentRow['payload'] as String) as Map<String, dynamic>;
    final p = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    final lines = buildDongpaOperatingPlan(
      state: DongpaOperatingState.fromJson(
        Map<String, dynamic>.from(parent['state'] as Map),
      ),
      config: DongpaConfig.fromJson(
        Map<String, dynamic>.from(parent['config'] as Map),
      ),
      tradingDate: p['date'] as String,
      previousClose: (p['previousClose'] as num).toDouble(),
      mode: DongpaMode.values.byName(p['mode'] as String),
      holidays: NyseCalendarStore.holidays,
    );
    if (row['trading_date'] != p['date'] ||
        operatingDigest(p['lines']) !=
            operatingDigest(lines.map((l) => l.toJson()).toList())) {
      throw const StorageError('불변 계획과 부모 원장 계산이 다릅니다.');
    }
  }
  for (final raw in dispositions) {
    final row = raw as Map;
    if (!dispositionKeys.add(
      '${row['scope']}:${row['trading_date']}:${row['line_id']}',
    )) {
      throw const StorageError('중복 미집행 증거입니다.');
    }
    final plan = archives.singleWhere(
      (r) => r['scope'] == row['scope'] && r['id'] == row['plan_id'],
    );
    final parent = (snapshot['operatingCheckpoints'] as List).singleWhere(
      (r) => r['scope'] == row['scope'] && r['id'] == row['checkpoint_id'],
    );
    validateLineDisposition(
      row,
      plan as Map,
      policies: snapshot['executionPolicies'] as List? ?? [],
      configHash:
          (jsonDecode(parent['payload'] as String) as Map)['configHash']
              as String,
    );
    if ((snapshot['operatingLinks'] as List).any(
      (r) =>
          r['scope'] == row['scope'] &&
          r['trading_date'] == row['trading_date'] &&
          r['line_id'] == row['line_id'],
    )) {
      throw const StorageError('미제출 증거와 실제 주문 연결이 충돌합니다.');
    }
  }
}
