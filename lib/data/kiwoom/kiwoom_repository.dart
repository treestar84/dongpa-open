import '../../core/error.dart';
import '../../core/trading_date.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import 'kiwoom_client.dart';
import 'kiwoom_endpoints.dart';

/// US stock REST contract pinned in kiwoom_endpoints.dart. No domestic fallbacks.
class KiwoomRepository implements BrokerAccountRepository {
  KiwoomRepository({KiwoomClient? client}) : _client = client;
  final KiwoomClient? _client;
  KiwoomClient get _requiredClient =>
      _client ?? (throw StateError('Kiwoom client is not configured'));
  @override
  BrokerId get brokerId => BrokerId.kiwoom;
  @override
  bool get isMock => _requiredClient.isMock;
  @override
  String get accountNo => _requiredClient.accountNo;

  @override
  Future<AccountBalance> getBalance() async {
    final client = _requiredClient;
    final balance = await client.queryPaged(
      KiwoomEndpoints.balanceInquire,
      apiId: KiwoomTrIds.usBalance,
      body: const {},
    );
    final deposits = await client.queryPaged(
      KiwoomEndpoints.depositInquire,
      apiId: KiwoomTrIds.usDeposit,
      body: const {},
    );
    final summary = balance.bodies.first;
    _usd(summary);
    final usd = deposits.rows.where((r) => r['crnc_code'] == 'USD').toList();
    // Missing currency is not evidence of zero cash.
    if (usd.length != 1) throw const ParseError('키움 USD 예수금을 확인할 수 없습니다.');
    return AccountBalance(
      cashUsd: _number(usd.single, 'fc_entra'),
      cashKrw: _number(deposits.bodies.first, 'krw_entra'),
      totalEvalUsd: _number(summary, 'tot_evlt_amt', nonNegative: true),
      reportedStockTotalUsd: _text(summary, 'tot_evlt_amt'),
      totalPurchaseUsd: _number(summary, 'tot_prch_amt', nonNegative: true),
      unrealizedPnlUsd: _number(summary, 'tot_pl_amt'),
      positions: balance.rows
          .map((r) {
            _usd(r);
            final venue = _exchange(_text(r, 'stex_nm'));
            return Position(
              report: PositionReport(
                currency: 'USD',
                exchange: venue,
                qty: _text(r, 'poss_qty'),
                orderableQty: _text(r, 'sell_alowq'),
                avgPrice: _text(r, 'frgn_stk_book_uv'),
                evalUsd: _text(r, 'evlt_amt'),
                pnlUsd: _text(r, 'pl_amt'),
              ),
              symbol: _text(r, 'stk_cd'),
              exchange: venue,
              qty: _integer(r, 'poss_qty').toString(),
              orderableQty: _integer(r, 'sell_alowq').toString(),
              avgPrice: _number(r, 'frgn_stk_book_uv', nonNegative: true),
              evalUsd: _number(r, 'evlt_amt', nonNegative: true),
              pnlUsd: _number(r, 'pl_amt'),
              name: r['frgn_stk_nm'] as String?,
            );
          })
          .toList(growable: false),
    );
  }

  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    final page = await _requiredClient.queryPaged(
      KiwoomEndpoints.pendingOrderInquire,
      apiId: KiwoomTrIds.usPendingOrders,
      body: const {'slby_tp': '0'},
    );
    return page.rows
        .map((r) {
          _usd(r);
          final qty = _integer(r, 'ord_qty', positive: true);
          final remaining = _integer(r, 'ord_remnq');
          if (remaining > qty) throw const ParseError('키움 미체결 수량이 주문수량보다 큽니다.');
          return PendingOrder(
            orderNo: _text(r, 'ord_no'),
            symbol: _text(r, 'stk_cd'),
            exchange: _exchange(_text(r, 'stex_nm')),
            side: _side(_text(r, 'slby_tp')),
            qty: qty.toString(),
            remainingQty: remaining.toString(),
            price: _number(r, 'ord_uv', nonNegative: true),
            orderTime: _text(r, 'ord_time'),
            // ust21050 omits the order date. Do not invent one for identity matching.
          );
        })
        .where((r) => r.remainingQty != '0')
        .toList(growable: false);
  }

  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async {
    if (parseTradingDate(fromDate).isAfter(parseTradingDate(toDate))) {
      throw const BusinessError('체결 조회 시작일이 종료일보다 늦습니다.');
    }
    final page = await _requiredClient.queryPaged(
      KiwoomEndpoints.filledOrderInquire,
      apiId: KiwoomTrIds.usFilledOrders,
      body: {'strt_dt': fromDate, 'end_dt': toDate, 'slby_tp': '0'},
    );
    final fills = <FilledOrder>[];
    for (final r in page.rows) {
      _usd(r);
      final qty = _integer(r, 'ord_qty', positive: true);
      final filled = _integer(r, 'cntr_qty');
      if (filled > qty) throw const ParseError('키움 체결수량이 주문수량보다 큽니다.');
      if (filled == 0) {
        continue; // Period query includes unfilled/cancelled orders.
      }
      final date = _text(r, 'ord_dt');
      parseTradingDate(date);
      if (date.compareTo(fromDate) < 0 || date.compareTo(toDate) > 0) {
        throw const ParseError('키움 체결일이 조회 범위를 벗어났습니다.');
      }
      fills.add(
        FilledOrder(
          orderNo: _text(r, 'ord_no'),
          symbol: _text(r, 'stk_cd'),
          exchange: _exchange(_text(r, 'stex_nm')),
          side: _side(_text(r, 'slby_tp_nm')),
          ordQty: qty.toString(),
          filledQty: filled.toString(),
          filledPrice: _number(r, 'cntr_uv', positive: true),
          orderTime: _text(r, 'ord_time'),
          tradingDate: date,
        ),
      );
    }
    return fills;
  }

  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async {
    final r = await _requiredClient.query(
      KiwoomEndpoints.usCurrentPrice,
      apiId: KiwoomTrIds.usCurrentPrice,
      body: {'stk_cd': _symbol(symbol), 'stex_tp': _exchangeCode(exchange)},
    );
    // Quote sign is a direction indicator in Kiwoom's quote contract.
    final price = _number(r, 'cur_prc').abs();
    if (price == 0) throw const ParseError('키움 현재가가 0입니다.');
    return CurrentPrice(
      symbol: _symbol(symbol),
      price: price,
      previousClose: _number(r, 'base_close_pric', positive: true),
      changeRate: _number(r, 'flu_rt'),
    );
  }

  @override
  Future<double> getUsdKrwRate() async {
    final r = await _requiredClient.query(
      KiwoomEndpoints.usFxRate,
      apiId: KiwoomTrIds.usFxRate,
      body: const {'exch_tp': '1'},
    );
    return _number(r, 'aplc_exrt', positive: true);
  }

  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    _number({'price': price}, 'price', positive: true);
    final r = await _requiredClient.query(
      KiwoomEndpoints.usOrderableQty,
      apiId: KiwoomTrIds.usOrderableQty,
      body: {
        'stk_cd': _symbol(symbol),
        'stex_tp': _exchangeCode(exchange),
        'uv': price,
      },
    );
    _usd(r);
    // Use the explicitly non-margin USD amount; never KRW or 50% leverage fields.
    final amount = _number(r, 'min_ord_alowa', nonNegative: true);
    final qty = _integer(r, 'min_ord_alowq');
    return OrderableAmount(
      currency: 'USD',
      orderableAmountUsd: amount,
      maxOrderableQty: qty,
      exchangeRate: await getUsdKrwRate(),
    );
  }

  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side,
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    _blockUnverifiedLiveOrder();
    if (side != 'buy' && side != 'sell') {
      throw const BusinessError('매수/매도 구분이 잘못되었습니다.');
    }
    _integer({'qty': qty}, 'qty', positive: true);
    final code = switch (method.toUpperCase()) {
      'LOC' => '30',
      'LIMIT' => '00',
      'MOC' when side == 'sell' => '33',
      _ => throw const BusinessError('키움에서 검증되지 않은 주문 유형입니다. MOC는 매도만 지원합니다.'),
    };
    if (code != '33') _number({'price': price}, 'price', positive: true);
    final r = await _requiredClient.post(
      KiwoomEndpoints.usOrderSubmit,
      apiId: side == 'buy' ? KiwoomTrIds.usBuy : KiwoomTrIds.usSell,
      body: {
        'stk_cd': _symbol(symbol),
        'stex_tp': _exchangeCode(exchange),
        'ord_qty': qty,
        'ord_uv': code == '33' ? '' : price,
        'trde_tp': code,
      },
    );
    // Order response does not supply a broker timestamp.
    return OrderSubmitResult(orderNo: _receipt(r), orderTime: '');
  }

  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    _blockUnverifiedLiveOrder();
    if (orderNo.trim().isEmpty) throw const BusinessError('취소할 주문번호가 없습니다.');
    // ust20003 cancels the order; the contract has no quantity/price input.
    final r = await _requiredClient.post(
      KiwoomEndpoints.usOrderCancel,
      apiId: KiwoomTrIds.usCancel,
      body: {
        'orig_ord_no': orderNo,
        'stk_cd': _symbol(symbol),
        'stex_tp': _exchangeCode(exchange),
      },
    );
    return CancelResult(cancelOrderNo: _receipt(r), originalOrderNo: orderNo);
  }

  void _blockUnverifiedLiveOrder() {
    if (!_requiredClient.isMock && !kiwoomUsOrderSpecVerified) {
      throw const BusinessError(
        '키움 미국주식 API 계약은 구현됐지만 모의·기기 검증이 완료되지 않아 실전 주문이 차단되어 있습니다.',
      );
    }
  }

  static String _symbol(String value) {
    if (value.trim().isEmpty) throw const BusinessError('종목코드가 없습니다.');
    return value.trim().toUpperCase();
  }

  static String _exchangeCode(String value) => switch (_exchange(value)) {
    'NASD' => 'ND',
    'NYSE' => 'NY',
    'AMEX' => 'NA',
    _ => throw StateError('exchange'),
  };
  static String _exchange(String value) => switch (value.trim().toUpperCase()) {
    'ND' || 'NASD' || 'NASDAQ' || '나스닥' => 'NASD',
    'NY' || 'NYSE' || '뉴욕' => 'NYSE',
    'NA' || 'AMEX' || '아멕스' => 'AMEX',
    _ => throw ParseError('확인되지 않은 키움 거래소: $value'),
  };
  static String _side(String value) => switch (value.trim()) {
    '1' || '매도' => 'sell',
    '2' || '매수' => 'buy',
    _ => throw const ParseError('키움 매매 방향을 확인할 수 없습니다.'),
  };
  static void _usd(Map<String, dynamic> r) {
    if (_text(r, 'crnc_code') != 'USD') {
      throw const ParseError('USD 이외의 금액을 미국주식 원장에 합산할 수 없습니다.');
    }
  }

  static String _text(Map<String, dynamic> r, String key) {
    final value = r[key];
    if (value is! String || value.trim().isEmpty) {
      throw ParseError('키움 필수 필드 누락: $key');
    }
    return value.trim();
  }

  static double _number(
    Map<String, dynamic> r,
    String key, {
    bool positive = false,
    bool nonNegative = false,
  }) {
    final raw = r[key];
    final value = raw is String
        ? double.tryParse(raw.replaceAll(',', '').trim())
        : null;
    if (value == null ||
        !value.isFinite ||
        (positive && value <= 0) ||
        (nonNegative && value < 0)) {
      throw ParseError('키움 숫자 필드 오류: $key');
    }
    return value;
  }

  static int _integer(
    Map<String, dynamic> r,
    String key, {
    bool positive = false,
  }) {
    final raw = r[key];
    final value = raw is String ? int.tryParse(raw.trim()) : null;
    if (value == null || value < 0 || (positive && value == 0)) {
      throw ParseError('키움 정수 필드 오류: $key');
    }
    return value;
  }
}

String _receipt(Map<String, dynamic> response) {
  final value = response['ord_no'];
  if (value is! String ||
      value.trim().isEmpty ||
      RegExp(r'^0+$').hasMatch(value.trim())) {
    throw const KiwoomOrderResultUnknownError();
  }
  return value.trim();
}
