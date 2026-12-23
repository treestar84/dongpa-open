import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../domain/orders/us_order_session.dart';
import '../dongpa/dongpa_calc.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';
import 'paper_fill_engine.dart';
import 'paper_session_models.dart';

/// broker-scoped 페이퍼 세션 상태 전체(지갑 + 미체결 큐 + 체결 이력 +
/// 정산완료 날짜셋)를 하나의 JSON 문서로 영속한다.
class _PaperSessionState {
  const _PaperSessionState({
    required this.wallet,
    required this.queue,
    required this.fillHistory,
    required this.settledDates,
    required this.rejectionLog,
  });

  final PaperWallet wallet;
  final List<PaperOrder> queue;
  final List<PaperFillReport> fillHistory;
  final Set<String> settledDates;

  /// 매수 여력 부족으로 거부된 주문 기록(append-only). [PaperOrder.status]는
  /// 항상 [PaperOrderStatus.rejected], [PaperOrder.rejectionReason]에 사유가
  /// 담긴다.
  final List<PaperOrder> rejectionLog;

  _PaperSessionState copyWith({
    PaperWallet? wallet,
    List<PaperOrder>? queue,
    List<PaperFillReport>? fillHistory,
    Set<String>? settledDates,
    List<PaperOrder>? rejectionLog,
  }) {
    return _PaperSessionState(
      wallet: wallet ?? this.wallet,
      queue: queue ?? this.queue,
      fillHistory: fillHistory ?? this.fillHistory,
      settledDates: settledDates ?? this.settledDates,
      rejectionLog: rejectionLog ?? this.rejectionLog,
    );
  }

  factory _PaperSessionState.empty(double initialCashUsd) => _PaperSessionState(
    wallet: PaperWallet(cashUsd: initialCashUsd, holdings: const {}),
    queue: const [],
    fillHistory: const [],
    settledDates: const {},
    rejectionLog: const [],
  );

  factory _PaperSessionState.fromJson(Map<String, dynamic> json) {
    final rawQueue = json['queue'] as List<dynamic>? ?? const [];
    final rawFills = json['fillHistory'] as List<dynamic>? ?? const [];
    final rawSettled = json['settledDates'] as List<dynamic>? ?? const [];
    final rawRejections = json['rejectionLog'] as List<dynamic>? ?? const [];
    return _PaperSessionState(
      wallet: PaperWallet.fromJson(
        json['wallet'] as Map<String, dynamic>? ?? const {},
      ),
      queue: rawQueue
          .whereType<Map<String, dynamic>>()
          .map(PaperOrder.fromJson)
          .toList(),
      fillHistory: rawFills
          .whereType<Map<String, dynamic>>()
          .map(PaperFillReport.fromJson)
          .toList(),
      settledDates: rawSettled.whereType<String>().toSet(),
      rejectionLog: rawRejections
          .whereType<Map<String, dynamic>>()
          .map(PaperOrder.fromJson)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'wallet': wallet.toJson(),
    'queue': queue.map((o) => o.toJson()).toList(),
    'fillHistory': fillHistory.map((f) => f.toJson()).toList(),
    'settledDates': settledDates.toList(),
    'rejectionLog': rejectionLog.map((o) => o.toJson()).toList(),
  };
}

/// 모듈 E — PaperSession 저장소. 실계좌와 완전히 분리된 broker-scoped
/// 파일에 가상 지갑/주문큐/체결이력을 영속한다. 수수료/SEC fee 계산은
/// `lib/data/dongpa/dongpa_calc.dart`의 기존 순수 함수를 그대로 호출한다
/// (엔진 로직 무변경 원칙).
class PaperSessionStore {
  const PaperSessionStore({
    this.brokerScope,
    this.commissionRate = 0.0007,
    this.secFeeRate = 0.0,
    this.initialCashUsd = 0,
  });

  final String? brokerScope;
  final double commissionRate;
  final double secFeeRate;
  final double initialCashUsd;

  /// rejectionLog는 append-only라 무한 성장을 막기 위해 최근 이 건수만 보존한다.
  static const int _rejectionLogMaxEntries = 200;

  // 같은 파일에 대한 read-modify-write(load→save)를 직렬화해, 동시 변형 시
  // 나중 쓰기가 앞 쓰기를 덮는 경합을 막는다. provider가 인스턴스를 공유하지만
  // 경로별 정적 락이라 같은 파일을 가리키는 별개 인스턴스끼리도 직렬화된다
  // (const 생성자 유지를 위해 인스턴스 필드 대신 정적 맵 사용).
  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String key, Future<T> Function() op) {
    final prev = _writeLocks[key] ?? Future<void>.value();
    final result = prev.then((_) => op());
    _writeLocks[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String> _filePath() =>
      AppPaths.paperSessionFile(brokerScope: brokerScope);

  Future<_PaperSessionState> _loadState() async {
    final raw = await JsonStore.read(await _filePath());
    if (raw == null) return _PaperSessionState.empty(initialCashUsd);
    return _PaperSessionState.fromJson(raw);
  }

  Future<void> _saveState(_PaperSessionState state) async {
    await JsonStore.write(await _filePath(), state.toJson());
  }

  Future<PaperWallet> loadWallet() async => (await _loadState()).wallet;

  Future<void> saveWallet(PaperWallet wallet) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final state = await _loadState();
      await _saveState(state.copyWith(wallet: wallet));
    });
  }

  Future<double> availableCashUsd() async => _availableCash(await _loadState());

  double _availableCash(_PaperSessionState state) {
    var available = state.wallet.cashUsd;
    for (final o in state.queue.where(
      (o) => o.status == PaperOrderStatus.pending && o.side == 'buy',
    )) {
      if (o.method == 'MOC' || o.price <= 0) return 0;
      final amount = o.price * o.qty;
      available -= amount + calcCommission(amount, commissionRate);
    }
    return available.isFinite && available > 0 ? available : 0;
  }

  Future<List<PaperOrder>> loadQueue() async => (await _loadState()).queue;

  Future<void> appendOrder(PaperOrder order) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final state = await _loadState();
      if (state.queue.any((pending) => pending.id == order.id)) {
        throw const BusinessError('이미 접수된 페이퍼 주문입니다.');
      }
      if (order.side == 'buy') {
        final available = _availableCash(state);
        final amount = order.price * order.qty;
        final cost = amount + calcCommission(amount, commissionRate);
        if (available <= 0 || !cost.isFinite || cost > available) {
          throw const BusinessError(
            '대기 중인 주문과 수수료를 반영하면 가상 지갑의 매수 가능 금액이 부족합니다.',
          );
        }
      } else {
        final holding = state.wallet.holdings[order.symbol];
        final reserved = state.queue
            .where(
              (o) =>
                  o.status == PaperOrderStatus.pending &&
                  o.side == 'sell' &&
                  o.symbol == order.symbol,
            )
            .fold<int>(0, (qty, o) => qty + o.qty);
        if (holding == null ||
            holding.exchange != order.exchange ||
            order.qty > holding.qty - reserved) {
          throw const BusinessError('대기 중인 매도를 반영하면 가상 지갑의 매도 가능 수량이 부족합니다.');
        }
      }
      await _saveState(state.copyWith(queue: [...state.queue, order]));
    });
  }

  /// 큐에서 미체결 주문을 제거한다(사용자 취소). 이미 체결/만료된 주문은
  /// 큐에 남아있지 않으므로 오류를 반환한다.
  Future<void> cancelOrder(String orderId) async {
    final path = await _filePath();
    return _serialized(path, () async {
      final state = await _loadState();
      final updated = state.queue.where((o) => o.id != orderId).toList();
      if (updated.length == state.queue.length) {
        throw const BusinessError('이미 체결·만료되었거나 취소한 페이퍼 주문입니다.');
      }
      await _saveState(state.copyWith(queue: updated));
    });
  }

  Future<List<PaperFillReport>> loadFillHistory() async =>
      (await _loadState()).fillHistory;

  /// 매수 여력 부족으로 거부된 주문 이력(append-only, 오래된 순).
  Future<List<PaperOrder>> loadRejectionLog() async =>
      (await _loadState()).rejectionLog;

  /// 해당 미국 거래일에 제출된 SOXL 주문을 [closePrice]로 정산해 지갑에 반영한다.
  /// 같은 날짜([date]의 연-월-일)에 이미 정산한 적이 있으면 아무 것도 하지
  /// 않고 빈 리스트를 반환한다(멱등 — 앱을 하루에 여러 번 열어도 중복 체결/
  /// 중복 수수료 차감이 발생하지 않는다).
  Future<List<PaperFillReport>> settleDay(
    DateTime date,
    double closePrice,
  ) async {
    final path = await _filePath();
    return _serialized(path, () => _settleDay(date, closePrice));
  }

  Future<List<PaperFillReport>> _settleDay(
    DateTime date,
    double closePrice,
  ) async {
    if (!closePrice.isFinite || closePrice <= 0) {
      throw const BusinessError('유효한 SOXL 종가가 필요합니다.');
    }
    final dateKey = dateDash(date);
    final state = await _loadState();
    if (state.settledDates.contains(dateKey)) return const [];

    var wallet = state.wallet;
    final remainingQueue = <PaperOrder>[];
    final newFills = <PaperFillReport>[];
    final newRejections = <PaperOrder>[];

    for (final order in state.queue) {
      if (order.status != PaperOrderStatus.pending ||
          order.symbol != 'SOXL' ||
          dateDash(nextUsOrderSession(order.submittedAt)) != dateKey) {
        remainingQueue.add(order);
        continue;
      }
      final settled = settleAtClose(order, closePrice, date);
      if (settled.status != PaperOrderStatus.filled) {
        // expired 주문은 큐에서 제거되고 체결 이력에는 남기지 않는다(미체결
        // 만료는 체결이 아니므로).
        continue;
      }

      if (settled.side == 'buy') {
        final amount = calcBuyAmount(settled.fillPrice!, settled.qty);
        final commission = calcCommission(amount, commissionRate);
        if (wallet.cashUsd < amount + commission) {
          // 매수 체결 자격은 있었으나(LOC/MOC 조건 충족) 현금 잔고가
          // 체결금액+수수료에 못 미친다 — 미체결(거부) 처리하고 큐에서
          // 제거한다. 지갑은 변경하지 않는다(음수 잔고 방지, 매도의
          // clamp와 대칭되는 보수적 처리). 사유는 rejectionLog에 남긴다.
          newRejections.add(
            settled.copyWith(
              status: PaperOrderStatus.rejected,
              rejectionReason:
                  '매수 여력 부족: 필요 \$${(amount + commission).toStringAsFixed(2)} '
                  '> 잔고 \$${wallet.cashUsd.toStringAsFixed(2)}',
            ),
          );
          continue;
        }
        wallet = _applyFill(wallet, settled);
        newFills.add(
          PaperFillReport(
            order: settled,
            fillPrice: settled.fillPrice!,
            deviationFromClose: settled.fillPrice! - closePrice,
            filledQty: settled.qty,
          ),
        );
      } else {
        final heldQty = wallet.holdings[settled.symbol]?.qty ?? 0;
        final actualQty = settled.qty <= heldQty ? settled.qty : heldQty;
        if (actualQty <= 0) {
          newRejections.add(
            settled.copyWith(
              status: PaperOrderStatus.rejected,
              rejectionReason: '매도 가능한 가상 보유 수량이 없습니다.',
            ),
          );
          continue;
        }
        wallet = _applyFill(wallet, settled);
        newFills.add(
          PaperFillReport(
            order: settled,
            fillPrice: settled.fillPrice!,
            deviationFromClose: settled.fillPrice! - closePrice,
            filledQty: actualQty,
          ),
        );
      }
    }

    final combinedRejectionLog = [...state.rejectionLog, ...newRejections];
    final cappedRejectionLog =
        combinedRejectionLog.length > _rejectionLogMaxEntries
        ? combinedRejectionLog.sublist(
            combinedRejectionLog.length - _rejectionLogMaxEntries,
          )
        : combinedRejectionLog;

    final updatedState = state.copyWith(
      wallet: wallet,
      queue: remainingQueue,
      fillHistory: [...state.fillHistory, ...newFills],
      settledDates: {...state.settledDates, dateKey},
      rejectionLog: cappedRejectionLog,
    );
    await _saveState(updatedState);
    return newFills;
  }

  PaperWallet _applyFill(PaperWallet wallet, PaperOrder order) {
    final fillPrice = order.fillPrice!;
    final holdings = Map<String, PaperHolding>.from(wallet.holdings);

    if (order.side == 'buy') {
      final amount = calcBuyAmount(fillPrice, order.qty);
      final commission = calcCommission(amount, commissionRate);
      final existing = holdings[order.symbol];
      final newQty = (existing?.qty ?? 0) + order.qty;
      final newAvg = existing == null || existing.qty <= 0
          ? fillPrice
          : ((existing.avgPrice * existing.qty) + amount) / newQty;
      holdings[order.symbol] = PaperHolding(
        qty: newQty,
        avgPrice: newAvg,
        exchange: order.exchange,
      );
      return wallet.copyWith(
        cashUsd: wallet.cashUsd - amount - commission,
        holdings: holdings,
      );
    }

    // sell — 매도 수량을 보유 수량으로 clamp한다. 요청 수량이 보유분을 초과하면
    // 초과분은 미체결로 간주(체결/거부 중 보수적인 쪽): 없는 주식을 팔아 가짜
    // 현금이 생기지 않도록 실제 보유분만 매도 대금으로 반영한다.
    final existing = holdings[order.symbol];
    final heldQty = existing?.qty ?? 0;
    final sellQty = order.qty <= heldQty ? order.qty : heldQty;
    final amount = calcSellAmount(sellQty, fillPrice);
    final feeSec = calcSellCommissionSec(amount, commissionRate, secFeeRate);
    final remainingQty = heldQty - sellQty;
    if (existing != null && remainingQty > 0) {
      holdings[order.symbol] = existing.copyWith(qty: remainingQty);
    } else {
      holdings.remove(order.symbol);
    }
    return wallet.copyWith(
      cashUsd: wallet.cashUsd + amount - feeSec,
      holdings: holdings,
    );
  }
}
