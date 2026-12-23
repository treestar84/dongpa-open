part of 'dongpa_operating_store.dart';

enum UsdMovementKind { rpPurchase, rpRedemption, deposit, withdrawal }

enum UsdMovementOwner { outside, dongpa }

/// Posted USD statement facts. No RP balance is inferred from KRW valuation.
class UsdCashMovement {
  const UsdCashMovement({
    required this.id,
    required this.postedAt,
    required this.kind,
    required this.owner,
    required this.principalUsd,
    this.cycleId = '',
    this.interestUsd = '0',
    this.taxUsd = '0',
    this.feeUsd = '0',
  });
  final String id, principalUsd, cycleId, interestUsd, taxUsd, feeUsd;
  final DateTime postedAt;
  final UsdMovementKind kind;
  final UsdMovementOwner owner;

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': postedAt.toUtc().toIso8601String(),
    'kind': kind.name,
    'owner': owner.name,
    'currency': 'USD',
    'principal': principalUsd,
    'cycleId': cycleId,
    'interest': interestUsd,
    'tax': taxUsd,
    'fee': feeUsd,
  };
  factory UsdCashMovement.fromJson(Map j) {
    final result = UsdCashMovement(
      id: j['id'] as String,
      postedAt: DateTime.parse(j['at'] as String),
      kind: UsdMovementKind.values.byName(j['kind'] as String),
      owner: UsdMovementOwner.values.byName(j['owner'] as String),
      principalUsd: j['principal'] as String,
      cycleId: j['cycleId'] as String,
      interestUsd: j['interest'] as String,
      taxUsd: j['tax'] as String,
      feeUsd: j['fee'] as String,
    );
    final rp =
        result.kind == UsdMovementKind.rpPurchase ||
        result.kind == UsdMovementKind.rpRedemption;
    final principal = settlementMoney(result.principalUsd);
    final interest = settlementMoney(result.interestUsd);
    final tax = settlementMoney(result.taxUsd);
    final fee = settlementMoney(result.feeUsd);
    if (j['currency'] != 'USD' ||
        result.id.trim().isEmpty ||
        principal <= Decimal.zero ||
        interest < Decimal.zero ||
        tax < Decimal.zero ||
        fee < Decimal.zero ||
        (result.owner == UsdMovementOwner.dongpa &&
            (!rp || result.cycleId.trim().isEmpty)) ||
        (result.kind != UsdMovementKind.rpRedemption &&
            (interest != Decimal.zero ||
                tax != Decimal.zero ||
                fee != Decimal.zero))) {
      throw const BusinessError('USD 이동 원금·이자·세금·소유 배정을 확인하세요.');
    }
    return result;
  }
}

extension DongpaCashMovements on DongpaOperatingStore {
  Future<
    ({
      String checkpointId,
      DateTime fromAt,
      DongpaOperatingReviewBasis basis,
      List<UsdCashMovement> recorded,
    })
  >
  usdMovementReview() async {
    final key = await _scope();
    return (await database()).transaction((tx) async {
      final parent = await readOperatingCheckpoint(tx, key);
      if (parent == null) throw const BusinessError('먼저 실제 회차·잔액을 확인하세요.');
      await _activeCloseParent(tx, key, parent.id);
      final row = await _latestObservation(tx, key);
      final current = _observation(row);
      _fresh(current, clock());
      final prior = (await tx.query(
        'broker_observations',
        where: 'scope = ? AND digest = ?',
        whereArgs: [key, parent.payload['sourceDigest']],
      )).single;
      final batch = await _cashMovementBatch(tx, key, parent.id);
      return (
        checkpointId: parent.id,
        fromAt: _observation(prior).observedAt,
        basis: DongpaOperatingReviewBasis(
          current,
          row['digest'] as String,
          await _revision(tx, key),
          scope: key,
          checkpoint: parent,
        ),
        recorded: (batch?['rows'] as List? ?? [])
            .map((r) => UsdCashMovement.fromJson(r as Map))
            .toList(),
      );
    });
  }

  /// A human statement attestation is deliberately distinct from API evidence.
  /// Re-querying never edits the checkpoint or grants a trading permission.
  Future<String> recordUsdMovements({
    required String expectedCheckpointId,
    required String expectedObservationDigest,
    required List<UsdCashMovement> movements,
    required String statementReference,
    required bool completePeriodChecked,
  }) async {
    if (!completePeriodChecked ||
        statementReference.trim().isEmpty ||
        movements.isEmpty) {
      throw const BusinessError('부모 원장 이후 전 기간 USD 명세·소유 배정을 확인하세요.');
    }
    final key = await _scope();
    if (!key.contains(':live:')) {
      throw const BusinessError('USD 이동 증거는 실제 계좌에서만 기록합니다.');
    }
    return (await database()).transaction((tx) async {
      final parent = await readOperatingCheckpoint(tx, key);
      if (parent?.id != expectedCheckpointId) {
        throw const BusinessError('확인 중 부모 원장이 바뀌었습니다.');
      }
      await _activeCloseParent(tx, key, expectedCheckpointId);
      final latest = await _latestObservation(tx, key);
      if (latest['digest'] != expectedObservationDigest) {
        throw const BusinessError('확인 중 계좌 조회가 바뀌었습니다. 다시 확인하세요.');
      }
      final current = _observation(latest);
      _fresh(current, clock());
      if (!current.balance.cashUsdVerified) {
        throw const BusinessError('실제 USD 예수금을 확인하지 못했습니다.');
      }
      final priorRows = await tx.query(
        'broker_observations',
        where: 'scope = ? AND digest = ?',
        whereArgs: [key, parent!.payload['sourceDigest']],
      );
      final prior = _observation(priorRows.single);
      final rows = movements.map((m) => m.toJson()).toList()
        ..sort((a, b) {
          final at = (a['at'] as String).compareTo(b['at'] as String);
          return at == 0
              ? (a['id'] as String).compareTo(b['id'] as String)
              : at;
        });
      final existing = await tx.query(
        'dongpa_cash_movement_batches',
        where: 'scope = ? AND checkpoint_id = ?',
        whereArgs: [key, parent.id],
        orderBy: 'rowid DESC',
        limit: 1,
      );
      if (existing.isNotEmpty) {
        final old = jsonDecode(existing.single['payload'] as String) as Map;
        for (final row in old['rows'] as List) {
          if (!rows.any((r) => operatingDigest(r) == operatingDigest(row))) {
            throw const BusinessError(
              '기존 USD 이동을 수정·제거할 수 없습니다. 실제 회차·잔액을 다시 확인하세요.',
            );
          }
        }
        if (old['sourceDigest'] == latest['digest'] &&
            operatingDigest(old['rows']) == operatingDigest(rows)) {
          return existing.single['id'] as String;
        }
      }
      final payload = <String, dynamic>{
        'source': 'userStatement',
        'checkpointId': parent.id,
        'priorDigest': parent.payload['sourceDigest'],
        'sourceDigest': latest['digest'],
        'accountDigest': operatingAccountDigest(current),
        'fromAt': prior.observedAt.toUtc().toIso8601String(),
        'throughAt': current.observedAt.toUtc().toIso8601String(),
        'referenceHash': operatingDigest(statementReference.trim()),
        'completePeriodChecked': true,
        'rows': rows,
        if (existing.isNotEmpty) 'supersedesId': existing.single['id'],
      };
      _outsideAfterMovements(
        parent,
        prior,
        current,
        payload,
        requireReturned: false,
      );
      final id = operatingDigest([key, payload]);
      await tx.insert(
        'dongpa_cash_movement_batches',
        {
          'scope': key,
          'id': id,
          'checkpoint_id': parent.id,
          'payload': jsonEncode(payload),
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      return id;
    });
  }
}

Future<Map<String, dynamic>?> _cashMovementBatch(
  DatabaseExecutor db,
  String scope,
  String checkpointId,
) async {
  final rows = await db.query(
    'dongpa_cash_movement_batches',
    where: 'scope = ? AND checkpoint_id = ?',
    whereArgs: [scope, checkpointId],
    orderBy: 'rowid DESC',
    limit: 1,
  );
  if (rows.isEmpty) return null;
  final row = rows.single;
  final payload = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
  if (operatingDigest([scope, payload]) != row['id'] ||
      payload['checkpointId'] != checkpointId) {
    throw const StorageError('USD 이동 증거의 해시가 다릅니다.');
  }
  return {'id': row['id'], ...payload};
}

Decimal _outsideAfterMovements(
  DongpaOperatingCheckpoint parent,
  BrokerObservation prior,
  BrokerObservation current,
  Map<String, dynamic>? batch, {
  bool requireReturned = true,
}) {
  var outside =
      settlementMoney(prior.balance.cashUsd.toString()) -
      settlementMoney(parent.state.cash.toString());
  if (outside < Decimal.zero) {
    throw const BusinessError('이전 현금 배정 증거가 다릅니다.');
  }
  if (batch == null) return outside;
  if (batch['source'] != 'userStatement' ||
      (batch['rows'] as List).isEmpty ||
      batch['completePeriodChecked'] != true ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(batch['referenceHash'] as String) ||
      batch['checkpointId'] != parent.id ||
      batch['priorDigest'] != parent.payload['sourceDigest'] ||
      batch['fromAt'] != prior.observedAt.toUtc().toIso8601String() ||
      DateTime.parse(
        batch['throughAt'] as String,
      ).isAfter(current.observedAt) ||
      operatingAccountDigest(current) != batch['accountDigest']) {
    throw const BusinessError('USD 이동 증거와 현재 잔액·기간이 다릅니다. 명세를 재확인하세요.');
  }
  final ids = <String>{};
  final openCycles = <String, Decimal>{};
  final closedCycles = <String>{};
  DateTime? previous;
  final through = DateTime.parse(batch['throughAt'] as String);
  for (final raw in batch['rows'] as List) {
    final m = UsdCashMovement.fromJson(raw as Map);
    if (!ids.add(m.id) ||
        !m.postedAt.isAfter(prior.observedAt) ||
        m.postedAt.isAfter(through) ||
        (previous != null && m.postedAt.isBefore(previous))) {
      throw const BusinessError('중복·범위 밖 USD 이동입니다. 게시 시간을 확인하세요.');
    }
    previous = m.postedAt;
    final principal = settlementMoney(m.principalUsd);
    final netInterest =
        settlementMoney(m.interestUsd) -
        settlementMoney(m.taxUsd) -
        settlementMoney(m.feeUsd);
    if (m.owner == UsdMovementOwner.outside) {
      outside += switch (m.kind) {
        UsdMovementKind.rpPurchase || UsdMovementKind.withdrawal => -principal,
        UsdMovementKind.rpRedemption => principal + netInterest,
        UsdMovementKind.deposit => principal,
      };
    } else if (m.kind == UsdMovementKind.rpPurchase) {
      if (openCycles.containsKey(m.cycleId) ||
          closedCycles.contains(m.cycleId)) {
        throw const BusinessError('RP 왕복 식별자가 중복입니다.');
      }
      openCycles[m.cycleId] = principal;
      final committed = openCycles.values.fold(Decimal.zero, (a, b) => a + b);
      if (committed > settlementMoney(parent.state.cash.toString())) {
        throw const BusinessError('동파 RP 원금이 부모 현금 배정을 초과합니다.');
      }
    } else {
      if (openCycles.remove(m.cycleId) != principal) {
        throw const BusinessError(
          '동파 RP의 전액 반환 원금·매수 근거가 다릅니다. 부분·혼합 상환은 사람이 확인하세요.',
        );
      }
      closedCycles.add(m.cycleId);
      outside += netInterest;
    }
    if (outside < Decimal.zero) {
      throw const BusinessError(
        '외부 현금 배정이 중간에 음수입니다. 동파 원금과 RP 소유권을 다시 확인하세요.',
      );
    }
  }
  if (requireReturned && openCycles.isNotEmpty) {
    throw const BusinessError(
      '동파 RP 원금이 아직 전액 반환되지 않았습니다. RP는 주문 가능 현금이 아닙니다.',
    );
  }
  return outside;
}

void validateCashMovementBackup(Map<String, dynamic> snapshot) {
  final rows = snapshot['cashMovementBatches'] as List;
  final ids = <String>{};
  for (final raw in rows) {
    final row = raw as Map;
    final p = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    if (!ids.add('${row['scope']}:${row['id']}') ||
        !RegExp(
          r'^(kis|kiwoom):live:[a-f0-9]{64}$',
        ).hasMatch(row['scope'] as String) ||
        row['checkpoint_id'] != p['checkpointId'] ||
        operatingDigest([row['scope'], p]) != row['id']) {
      throw const StorageError('USD 이동 백업의 범위·해시가 다릅니다.');
    }
    final parentRow = (snapshot['operatingCheckpoints'] as List).singleWhere(
      (r) => r['scope'] == row['scope'] && r['id'] == row['checkpoint_id'],
    );
    final parent = DongpaOperatingCheckpoint(
      id: parentRow['id'] as String,
      payload:
          jsonDecode(parentRow['payload'] as String) as Map<String, dynamic>,
    );
    Map observation(String digest) =>
        (snapshot['observations'] as List).singleWhere(
              (r) => r['scope'] == row['scope'] && r['digest'] == digest,
            )
            as Map;
    _outsideAfterMovements(
      parent,
      _observation(observation(p['priorDigest'] as String)),
      _observation(observation(p['sourceDigest'] as String)),
      p,
      requireReturned: false,
    );
    if (p['supersedesId'] != null) {
      final prior = rows.singleWhere(
        (r) =>
            r['scope'] == row['scope'] &&
            r['id'] == p['supersedesId'] &&
            r['checkpoint_id'] == row['checkpoint_id'],
      );
      final old = jsonDecode(prior['payload'] as String) as Map;
      if (p['supersedesId'] == row['id'] ||
          DateTime.parse(
            old['throughAt'] as String,
          ).isAfter(DateTime.parse(p['throughAt'] as String)) ||
          !(old['rows'] as List).every(
            (r) => (p['rows'] as List).any(
              (n) => operatingDigest(n) == operatingDigest(r),
            ),
          )) {
        throw const StorageError('USD 이동 증거를 수정·제거한 백업입니다.');
      }
    }
  }
}
