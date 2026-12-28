import '../../core/broker_fields.dart';
import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/config/kis_config.dart';
import '../../core/date_format.dart';
import '../../core/trading_date.dart';
import '../../core/time.dart' show nowEt;
import '../../domain/orders/broker_reservation.dart';
import 'dto/reservation_dto.dart';
import 'dto/reservation_submit_dto.dart';
import '../../domain/orders/reservation_submission.dart';
import '../../domain/orders/broker_order_outcome.dart';
import 'dto/balance_dto.dart';
import 'dto/account_assets_dto.dart';
import 'dto/ccnl_dto.dart';
import 'dto/nccs_dto.dart';
import 'dto/order_dto.dart';
import 'dto/orderable_dto.dart';
import 'dto/present_balance_dto.dart';
import 'dto/price_dto.dart';
import 'kis_client.dart';
import 'kis_endpoints.dart';

class KisRepository
    implements
        BrokerAccountRepository,
        BrokerReservationReader,
        BrokerReservationSubmitter {
  KisRepository({KisClient? client, DateTime Function()? marketClock})
    : _client = client,
      _marketClock = marketClock ?? nowEt;

  final DateTime Function() _marketClock;

  final KisClient? _client;

  KisClient get _requiredClient {
    final client = _client;
    if (client == null) throw StateError('KIS client is not configured');
    return client;
  }

  @override
  BrokerId get brokerId => BrokerId.kis;

  @override
  bool get isMock => _requiredClient.isMock;

  @override
  String get accountNo => _requiredClient.accountNo;

  @override
  void validateReservation(ReservationOrderRequest request) {
    if (request.method != 'LIMIT') {
      throw const BusinessError(
        'KIS LOC/MOC 예약 전송 코드는 준비됐지만 OpenAPI 지원이 확인되지 않았습니다. '
        '일반 지정가나 MOO로 바꾸지 않고 전송을 중단합니다.',
      );
    }
  }

  @override
  Future<ReservationReceipt> submitReservation(
    ReservationOrderRequest request,
  ) async {
    validateReservation(request);
    final client = _requiredClient;
    final buy = request.side == 'buy';
    final result = await client.post(
      KisEndpoints.reservationSubmit,
      trId: client.trId(
        buy ? TrIds.reservationBuyMock : TrIds.reservationSellMock,
        buy ? TrIds.reservationBuyReal : TrIds.reservationSellReal,
      ),
      body: kisReservationRequestBody(
        request,
        accountNo: client.accountNo,
        accountProductCode: client.accountProductCode,
      ),
    );
    return kisReservationReceipt(result, request.receiptDate);
  }

  @override
  Future<List<BrokerOrderOutcome>> getReservationOutcomes(String date) async {
    parseTradingDate(date);
    final client = _requiredClient;
    if (client.isMock) throw const BusinessError('실제 예약 주문 종료 증거만 조회합니다.');
    final page = await client.getPaged(
      KisEndpoints.ccnlInquire,
      trId: TrIds.ccnlReal,
      baseParams: buildKisCcnlInquireParams(
        accountNo: client.accountNo,
        accountProductCode: client.accountProductCode,
        isMock: false,
        fromDate: date,
        toDate: date,
      ),
      arrayKey: 'output',
    );
    if (page.bodies.any((b) => b['rt_cd'] != '0')) {
      throw const ParseError('예약 실주문 종료 조회 성공 코드가 누락되었습니다.');
    }
    final result = page.rows
        .map(kisOrderOutcome)
        .whereType<BrokerOrderOutcome>()
        .toList();
    if (result.any((o) => o.date != date)) {
      throw const ParseError('예약 실주문 종료 조회 날짜가 다릅니다.');
    }
    return result;
  }

  @override
  Future<List<BrokerReservation>> getReservations({
    required String fromDate,
    required String toDate,
  }) async {
    final client = _requiredClient;
    if (client.isMock) throw const BusinessError('KIS 예약 조회는 모의투자를 지원하지 않습니다.');
    final from = parseTradingDate(fromDate), to = parseTradingDate(toDate);
    if (from.isAfter(to) || to.difference(from).inDays >= 90) {
      throw const BusinessError('예약 조회 기간을 90일 이내로 지정하세요.');
    }
    final result = <BrokerReservation>[];
    for (final exchange in const ['NASD', 'NYSE', 'AMEX']) {
      final page = await client.getPaged(
        KisEndpoints.reservationInquire,
        trId: TrIds.reservationInquireReal,
        baseParams: {
          'CANO': client.accountNo,
          'ACNT_PRDT_CD': client.accountProductCode,
          'INQR_STRT_DT': dateCompact(from),
          'INQR_END_DT': dateCompact(to),
          'INQR_DVSN_CD': '00',
          'PRDT_TYPE_CD': '',
          'OVRS_EXCG_CD': exchange,
          'CTX_AREA_FK200': '',
          'CTX_AREA_NK200': '',
        },
        arrayKey: 'output',
      );
      if (page.bodies.any((b) => b['rt_cd'] != '0')) {
        throw const ParseError('KIS 예약 조회 성공 코드가 누락되었습니다.');
      }
      for (final row in page.rows) {
        final r = KisReservationDto.fromJson(row);
        if (r.exchange != exchange ||
            r.receiptDate.compareTo(fromDate) < 0 ||
            r.receiptDate.compareTo(toDate) > 0) {
          throw const ParseError('조회 범위 밖의 KIS 예약 응답입니다.');
        }
        result.add(r);
      }
    }
    requireReservationContinuity([], result);
    return result;
  }

  // ── 잔고 조회 ──────────────────────────────────────────────────────────────
  /// KIS 앱의 해외주식 계좌 화면과 맞추기 위해 체결기준현재잔고 API를
  /// 원화/외화 구분으로 각각 조회한다. 기존 해외주식 잔고 API는 미국
  /// 주간거래 가능종목 등의 평가금액이 HTS와 다를 수 있어 화면 표시용
  /// 원장으로 쓰지 않는다.
  @override
  Future<AccountBalance> getBalance() async {
    final foreign = await _getPresentBalanceRaw(wcrcFrcrDvsnCd: '02');
    final won = await _getPresentBalanceRaw(wcrcFrcrDvsnCd: '01');
    KisAccountAssets? assets;
    final notices = <String>[];
    if (!_requiredClient.isMock) {
      try {
        assets = KisAccountAssets.fromJson(
          await _requiredClient.get(
            KisEndpoints.accountAssetsInquire,
            trId: TrIds.accountAssetsReal,
            params: {
              'CANO': _requiredClient.accountNo,
              'ACNT_PRDT_CD': _requiredClient.accountProductCode,
              'INQR_DVSN_1': '',
              'BSPR_BF_DT_APLY_YN': '',
            },
          ),
          accountProductCode: _requiredClient.accountProductCode,
        );
      } catch (_) {
        // Supplemental failure is visible, but does not erase verified stock/cash facts.
        notices.add('RP 계좌자산 조회 미확인 — RP 금액을 0으로 간주하지 않습니다. 재조회하세요.');
      }
    }
    return _mapPresentBalance(
      foreign: foreign,
      won: won,
      assets: assets,
      notices: notices,
    );
  }

  Future<_PresentBalanceRaw> _getPresentBalanceRaw({
    required String wcrcFrcrDvsnCd,
  }) async {
    final client = _requiredClient;
    final page = await client.getPaged(
      KisEndpoints.presentBalanceInquire,
      trId: client.trId(TrIds.presentBalanceMock, TrIds.presentBalanceReal),
      baseParams: buildKisPresentBalanceInquireParams(
        accountNo: client.accountNo,
        accountProductCode: client.accountProductCode,
        wcrcFrcrDvsnCd: wcrcFrcrDvsnCd,
        nationCode: '000',
        marketCode: '00',
        inquiryDivisionCode: '00',
      ),
      arrayKey: 'output1',
      requiresContext: false,
    );

    final positions = <KisPresentBalancePosition>[];
    final currencies = <KisPresentBalanceCurrency>[];
    KisPresentBalanceSummary? summary;

    for (final body in page.bodies) {
      positions.addAll(
        _outputRows(body['output1']).map(KisPresentBalancePosition.fromJson),
      );
      currencies.addAll(
        _outputRows(body['output2']).map(KisPresentBalanceCurrency.fromJson),
      );
      summary ??= _firstPresentSummary(body['output3']);
    }

    return _PresentBalanceRaw(
      positions: positions,
      currencies: currencies,
      summary: summary,
    );
  }

  // 공식 해외주식 잔고 API 기반 레거시 매핑. 현재 화면 표시는
  // 체결기준현재잔고(getBalance)를 사용하지만, 비교/진단이 필요할 때 보존한다.
  Future<AccountBalance> getExchangeBalance() async {
    final client = _requiredClient;
    final trId = client.trId(TrIds.balanceMock, TrIds.balanceReal);

    // 공식 샘플 기준: 실전 NASD는 미국 전체, 모의는 거래소별 조회.
    final exchanges = kisBalanceExchangeCodes(isMock: client.isMock);
    final allPositions = <KisBalanceOutput2>[];
    KisBalanceOutput1? summary;

    for (final excg in exchanges) {
      final page = await client.getPaged(
        KisEndpoints.balanceInquire,
        trId: trId,
        baseParams: buildKisBalanceInquireParams(
          accountNo: client.accountNo,
          accountProductCode: client.accountProductCode,
          exchange: excg,
          currency: 'USD',
        ),
        arrayKey: 'output2',
      );

      allPositions.addAll(page.rows.map(KisBalanceOutput2.fromJson));
      summary ??= _firstBalanceSummary(page.bodies);
    }

    return _mapBalance(summary, allPositions);
  }

  KisBalanceOutput1? _firstBalanceSummary(List<Map<String, dynamic>> bodies) {
    for (final body in bodies) {
      final output1Raw = body['output1'];
      if (output1Raw is Map<String, dynamic>) {
        return KisBalanceOutput1.fromJson(output1Raw);
      }
      if (output1Raw is List && output1Raw.isNotEmpty) {
        final first = output1Raw.first;
        if (first is Map<String, dynamic>) {
          return KisBalanceOutput1.fromJson(first);
        }
      }
    }
    return null;
  }

  // ── 미체결 주문 조회 ───────────────────────────────────────────────────────
  @override
  Future<List<PendingOrder>> getPendingOrders() async {
    final client = _requiredClient;
    if (client.isMock) {
      // v1_해외주식-005 does not support mock accounts. v1_해외주식-007
      // returns all venues, sides and fill states. Inspect residuals only
      // after all pages have arrived, including partially filled orders.
      final today = _marketClock();
      final start = dateCompact(shiftCivilDate(today, -29));
      final end = dateCompact(today);
      final rows = await client.getAll(
        KisEndpoints.ccnlInquire,
        trId: TrIds.ccnlMock,
        baseParams: buildKisCcnlInquireParams(
          accountNo: client.accountNo,
          accountProductCode: client.accountProductCode,
          isMock: true,
          fromDate: start,
          toDate: end,
        ),
        arrayKey: 'output',
      );
      return _pendingFromRows(rows, range: (start, end));
    }
    final rows = await client.getAll(
      KisEndpoints.nccsInquire,
      trId: TrIds.nccsReal,
      baseParams: buildKisNccsInquireParams(
        accountNo: client.accountNo,
        accountProductCode: client.accountProductCode,
        exchange: 'NASD', // The live endpoint includes all US venues.
        sortSequence: '',
      ),
      arrayKey: 'output',
    );
    return _pendingFromRows(rows);
  }

  List<PendingOrder> _pendingFromRows(
    List<Map<String, dynamic>> rows, {
    (String, String)? range,
  }) {
    final pending = <(String, String, String), PendingOrder>{};
    final quantities = <(String, String, String), int>{};
    for (final row in rows) {
      final venue = row['ovrs_excg_cd']?.toString().trim().toUpperCase();
      if (range != null &&
          const {
            'SEHK',
            'SHAA',
            'SZAA',
            'TKSE',
            'HASE',
            'VNSE',
          }.contains(venue)) {
        continue;
      }
      if (!const {'NASD', 'NYSE', 'AMEX'}.contains(venue)) {
        throw const ParseError('KIS 미체결 주문의 미국 거래소를 확인할 수 없습니다.');
      }
      final date = row['ord_dt']?.toString().trim() ?? '';
      final number = row['odno']?.toString().trim() ?? '';
      try {
        parseTradingDate(date);
      } on FormatException {
        throw const ParseError('KIS 미체결 주문의 현지 주문일이 올바르지 않습니다.');
      }
      if (number.isEmpty ||
          (range != null &&
              (date.compareTo(range.$1) < 0 || date.compareTo(range.$2) > 0))) {
        throw const ParseError('KIS 미체결 주문번호 또는 조회 기간을 확인하세요.');
      }
      final remaining = _pendingQuantity(row['nccs_qty']);
      final key = (date, venue!, number);
      final previous = quantities[key];
      if (previous != null && previous != remaining) {
        throw const ParseError('같은 주문의 미체결 잔량이 달라졌습니다. 다시 조회하세요.');
      }
      quantities[key] = remaining;
      if (remaining == 0) continue;

      final raw = KisNccsOutput.fromJson(row);
      final ordered = _pendingQuantity(raw.ordQty);
      final filled = row['ft_ccld_qty'] == null && range == null
          ? 0
          : _pendingQuantity(row['ft_ccld_qty']);
      if (raw.ovrsStkSymb.trim().isEmpty ||
          remaining + filled > ordered ||
          const {
            '만료',
            '기간만료',
            '취소완료',
            '거부',
          }.contains(row['prcs_stat_name']?.toString().trim()) ||
          (row['rvse_cncl_dvsn'] ?? row['rvse_cncl_dvsn_cd']) == '02') {
        throw const ParseError('KIS 주문 상태와 미체결수량을 함께 확인할 수 없습니다.');
      }
      final item = PendingOrder(
        orderNo: number,
        symbol: raw.ovrsStkSymb.trim().toUpperCase(),
        exchange: venue,
        side: _orderSide(raw.sllBuyDvsnCd.trim()),
        qty: ordered.toString(),
        remainingQty: remaining.toString(),
        price: _requiredNonNegativeDouble(raw.ordUnpr, 'KIS 미체결 주문가격'),
        orderTime: raw.ordTmd,
        tradingDate: date,
      );
      final old = pending[key];
      if (old != null &&
          (old.symbol != item.symbol ||
              old.side != item.side ||
              old.qty != item.qty ||
              old.price != item.price ||
              old.orderTime != item.orderTime)) {
        throw const ParseError('같은 미체결 주문의 정보가 다릅니다. 다시 조회하세요.');
      }
      pending[key] = item;
    }
    return pending.values.toList(growable: false);
  }

  int _pendingQuantity(Object? raw) {
    final value = raw?.toString().trim() ?? '';
    if (!RegExp(r'^\d{1,12}(?:\.0+)?$').hasMatch(value)) {
      throw const ParseError('KIS 주문·체결·미체결수량이 올바르지 않습니다.');
    }
    return int.parse(value.split('.').first);
  }

  // ── 체결 내역 조회 ─────────────────────────────────────────────────────────
  @override
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  }) async {
    final client = _requiredClient;
    final trId = client.trId(TrIds.ccnlMock, TrIds.ccnlReal);
    final rows = await client.getAll(
      KisEndpoints.ccnlInquire,
      trId: trId,
      baseParams: buildKisCcnlInquireParams(
        accountNo: client.accountNo,
        accountProductCode: client.accountProductCode,
        isMock: client.isMock,
        fromDate: fromDate,
        toDate: toDate,
      ),
      arrayKey: 'output',
    );
    final fills = <FilledOrder>[];
    for (final row in rows) {
      final dto = KisCcnlOutput.fromJson(row);
      final filled = double.tryParse(dto.ftOrdQty);
      final ordered = double.tryParse(dto.ordQty);
      if (filled == null ||
          !filled.isFinite ||
          filled < 0 ||
          filled != filled.roundToDouble() ||
          ordered == null ||
          !ordered.isFinite ||
          ordered <= 0 ||
          ordered != ordered.roundToDouble() ||
          filled > ordered) {
        throw const ParseError('KIS 주문/체결수량이 누락되거나 잘못되었습니다.');
      }
      if (filled == 0) continue;
      if (!const {'01', '02'}.contains(dto.sllBuyDvsnCd)) {
        throw const ParseError('KIS 매매 방향을 확인할 수 없습니다.');
      }
      fills.add(_mapFilled(dto));
    }
    return fills;
  }

  // ── 현재가 조회 ───────────────────────────────────────────────────────────
  @override
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  }) async {
    final client = _requiredClient;
    final raw = await client.get(
      KisEndpoints.currentPrice,
      trId: TrIds.overseasPrice,
      params: {
        'AUTH': '',
        'EXCD': _quoteExchangeCode(exchange),
        'SYMB': symbol.trim().toUpperCase(),
      },
    );
    final output = raw['output'] as Map<String, dynamic>? ?? {};
    final dto = KisCurrentPriceOutput.fromJson(output);
    final currentPrice = _requiredPositiveDouble(dto.price, 'KIS 현재가');
    final previousClose = _requiredPositiveDouble(
      dto.previousClose,
      'KIS 전일종가',
    );
    return CurrentPrice(
      symbol: symbol.trim().toUpperCase(),
      price: currentPrice,
      previousClose: previousClose,
      changeRate: _optionalFiniteDouble(dto.changeRate) ?? 0,
    );
  }

  // ── USD/KRW 환율 조회 ─────────────────────────────────────────────────────
  @override
  Future<double> getUsdKrwRate({String symbol = 'AAPL'}) async {
    final client = _requiredClient;
    if (client.isMock) {
      // The price-detail endpoint is unavailable on the mock server.
      final foreign = await _getPresentBalanceRaw(wcrcFrcrDvsnCd: '02');
      final reference = _usdReferenceRate(foreign);
      if (reference == null) {
        throw const ParseError('KIS 모의 잔고에서 USD 기준환율을 확인할 수 없습니다.');
      }
      return reference;
    }
    final raw = await client.get(
      KisEndpoints.priceDetail,
      trId: TrIds.overseasPriceDetail,
      params: {'AUTH': '', 'EXCD': 'NAS', 'SYMB': symbol.trim().toUpperCase()},
    );
    final output = _firstOutputMap(raw['output']);
    final rate = _nullableNum(output['t_rate']?.toString());
    if (rate == null || rate <= 0) {
      throw const ParseError('KIS 현재가상세 응답에 유효한 당일환율이 없습니다.');
    }
    return rate;
  }

  // ── 주문 가능 조회 ────────────────────────────────────────────────────────
  @override
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  }) async {
    final client = _requiredClient;
    final raw = await client.get(
      KisEndpoints.orderableInquire,
      trId: client.trId(TrIds.orderableMock, TrIds.orderableReal),
      params: {
        'CANO': client.accountNo,
        'ACNT_PRDT_CD': client.accountProductCode,
        'OVRS_EXCG_CD': exchange.trim().toUpperCase(),
        'OVRS_ORD_UNPR': price.trim(),
        'ITEM_CD': symbol.trim().toUpperCase(),
      },
    );
    final output = raw['output'] as Map<String, dynamic>? ?? {};
    final dto = KisOrderableOutput.fromJson(output);
    final currency = dto.currency.trim().toUpperCase();
    if (currency.isEmpty) {
      throw const ParseError('KIS 주문가능조회 통화가 미확인입니다.');
    }
    return OrderableAmount(
      currency: currency,
      orderableAmountUsd: _requiredOutputDouble(
        output,
        const ['ovrs_ord_psbl_amt', 'ord_psbl_frcr_amt'],
        'KIS 주문가능금액',
        allowZero: true,
      ),
      maxOrderableQty: _requiredOutputInt(output, const [
        'max_ord_psbl_qty',
        'ord_psbl_qty',
      ], 'KIS 최대주문가능수량'),
      exchangeRate: _requiredOutputDouble(output, const [
        'exrt',
      ], 'KIS 주문가능조회 환율'),
    );
  }

  // ── 주문 제출 ──────────────────────────────────────────────────────────────
  @override
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side, // 'buy' | 'sell'
    required String qty,
    required String price,
    String method = 'LOC',
  }) async {
    final client = _requiredClient;
    final normalizedSide = side.trim().toLowerCase();
    final isBuy = normalizedSide == 'buy';
    final normalizedExchange = exchange.trim().toUpperCase();
    final trId = kisOrderTrId(
      isMock: client.isMock,
      exchange: normalizedExchange,
      side: normalizedSide,
    );

    final upperMethod = method.trim().toUpperCase();
    final atMarket = upperMethod == 'MOC' || upperMethod == 'MOO';
    final amount = double.tryParse(price.trim());
    if (atMarket && client.isMock) {
      throw const BusinessError(
        'KIS 모의투자는 지정가만 지원합니다. 시장가 주문을 지정가로 바꾸지 않았습니다.',
      );
    }
    if (atMarket && (isBuy || amount != 0)) {
      throw const BusinessError('KIS 미국주식 시장가 매도는 주문 단가가 0이어야 합니다.');
    }
    if (!atMarket && (amount == null || !amount.isFinite || amount <= 0)) {
      throw const BusinessError('KIS 지정가 주문의 단가를 확인하세요.');
    }
    final req = KisOrderRequest(
      cano: client.accountNo,
      acntPrdtCd: client.accountProductCode,
      ovrsExcgCd: normalizedExchange,
      pdno: symbol.trim().toUpperCase(),
      ordQty: qty.trim(),
      ovrsOrdUnpr: atMarket ? '0' : price.trim(),
      sllType: isBuy ? '' : '00',
      ordDvsn: kisOrderDivision(isMock: client.isMock, method: method),
    );

    final body = await client.post(
      KisEndpoints.orderSubmit,
      trId: trId,
      body: req.toJson(),
    );
    final result = KisOrderResponse.fromJson(body);
    return OrderSubmitResult(orderNo: result.odno, orderTime: result.ordTmd);
  }

  // ── 주문 취소 ──────────────────────────────────────────────────────────────
  @override
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  }) async {
    final client = _requiredClient;
    final normalizedExchange = exchange.trim().toUpperCase();
    final trId = client.trId(TrIds.cancelMock, TrIds.cancelReal);
    final req = KisCancelRequest(
      cano: client.accountNo,
      acntPrdtCd: client.accountProductCode,
      ovrsExcgCd: normalizedExchange,
      pdno: symbol.trim().toUpperCase(),
      orgOdno: orderNo.trim(),
      rvseQty: qty.trim(),
      ovrsOrdUnpr: '0',
    );
    final body = await client.post(
      KisEndpoints.orderCancel,
      trId: trId,
      body: req.toJson(),
    );
    return CancelResult(
      cancelOrderNo: KisOrderResponse.fromJson(body).odno,
      originalOrderNo: orderNo,
    );
  }

  // ── 매핑 헬퍼 ─────────────────────────────────────────────────────────────
  AccountBalance _mapBalance(
    KisBalanceOutput1? s,
    List<KisBalanceOutput2> positions,
  ) {
    return AccountBalance(
      cashUsd: double.tryParse(s?.frcaBlncAmt ?? '0') ?? 0,
      totalEvalUsd: double.tryParse(s?.ovrsStkEvluAmt ?? '0') ?? 0,
      unrealizedPnlUsd: double.tryParse(s?.ovrsStckEvluPflsAmt ?? '0') ?? 0,
      positions: positions
          .where((p) => (double.tryParse(p.ovrsCblcQty) ?? 0) > 0)
          .map(
            (p) => Position(
              symbol: p.ovrsStkSymb,
              exchange: p.ovrsExcgCd,
              qty: p.ovrsCblcQty,
              avgPrice: double.tryParse(p.pchsAvgPric) ?? 0,
              evalUsd: double.tryParse(p.ovrsStkEvluAmt) ?? 0,
              pnlUsd: double.tryParse(p.ovrsStckEvluPflsAmt) ?? 0,
            ),
          )
          .toList(),
    );
  }

  AccountBalance _mapPresentBalance({
    required _PresentBalanceRaw foreign,
    required _PresentBalanceRaw won,
    KisAccountAssets? assets,
    List<String> notices = const [],
  }) {
    _validatePresentBalancePayload(foreign);
    final foreignSummary = foreign.summary;
    final wonSummary = won.summary;
    final usdCashRow = _currencyRow(foreign.currencies, 'USD');
    final wonCashRow = _currencyRow(won.currencies, 'USD');
    final wonPositionsBySymbol = <String, KisPresentBalancePosition>{
      for (final p in won.positions)
        if (p.symbol.trim().isNotEmpty) p.symbol.trim().toUpperCase(): p,
    };

    final positions = foreign.positions
        .where(
          (p) =>
              _num(p.qty) > 0 ||
              _num(p.foreignEvalAmount) > 0 ||
              _num(p.foreignPurchaseAmount) > 0,
        )
        .map((p) {
          final symbol = p.symbol.trim().toUpperCase();
          final qty = _requiredNonNegativeDouble(p.qty, 'KIS 보유수량($symbol)');
          if (symbol.isEmpty && qty > 0) {
            throw const ParseError('KIS 잔고 응답의 보유종목 코드가 비어 있습니다');
          }
          if (qty > 0) {
            _requiredPositiveDouble(p.averagePrice, 'KIS 평균매입가($symbol)');
            _requiredNonNegativeDouble(
              p.foreignEvalAmount,
              'KIS 평가금액($symbol)',
            );
            _requiredFiniteDouble(p.evalPnlAmount, 'KIS 평가손익($symbol)');
          }
          final wonPosition = wonPositionsBySymbol[symbol];
          final venue = _presentExchangeCode(p);
          return Position(
            symbol: symbol,
            exchange: venue ?? ExchangeCode.nasd,
            report: PositionReport(
              exchange: venue,
              currency: p.currency == '0' ? null : p.currency,
              qty: p.reportedQty,
              orderableQty: p.reportedOrderableQty,
              avgPrice: p.reportedAveragePrice,
              evalUsd: p.reportedForeignEvalAmount,
              pnlUsd: p.reportedEvalPnlAmount,
              currentPrice: p.reportedCurrentPrice,
            ),
            qty: p.qty,
            avgPrice: _num(p.averagePrice),
            evalUsd: _num(p.foreignEvalAmount),
            pnlUsd: _num(p.evalPnlAmount),
            currency: p.currency == '0' ? 'USD' : p.currency,
            name: p.marketName.isEmpty || p.marketName == '0'
                ? null
                : p.marketName,
            currentPrice: _nullableNum(p.reportedCurrentPrice),
            orderableQty: p.reportedOrderableQty,
            evalKrw: _nullableNum(wonPosition?.foreignEvalAmount),
            pnlKrw: _nullableNum(wonPosition?.evalPnlAmount),
            pnlPctOverride: _nullableNum(p.reportedEvalPnlRate),
          );
        })
        .toList();

    final totalDepositUsd = _firstPositiveNullable([
      foreignSummary == null
          ? null
          : _nullableNum(foreignSummary.totalDepositAmount),
      usdCashRow == null ? null : _nullableNum(usdCashRow.foreignDepositAmount),
      foreignSummary == null
          ? null
          : _nullableNum(foreignSummary.depositAmount),
    ]);
    // Currency rows are authoritative for actual USD cash, including ZERO.
    // Account-wide totals/CMA or another currency must not fund USD orders.
    final cashUsd = usdCashRow == null
        ? (_requiredClient.isMock && foreign.currencies.isEmpty
              ? totalDepositUsd ?? 0
              : 0.0)
        : _requiredNonNegativeDouble(
            usdCashRow.foreignDepositAmount,
            'KIS USD 예수금',
          );
    final totalEvalUsd = _firstPositive([
      foreignSummary == null ? 0 : _num(foreignSummary.foreignEvalTotal),
      foreignSummary == null ? 0 : _num(foreignSummary.evalAmountSum),
      positions.fold<double>(0, (sum, p) => sum + p.evalUsd),
    ]);
    final totalAssetsUsd = _firstPositiveNullable([
      foreignSummary == null
          ? null
          : _nullableNum(foreignSummary.totalAssetsAmount),
      foreignSummary == null
          ? null
          : _nullableNum(foreignSummary.totalForeignBalanceSum),
      _sumNullable([totalDepositUsd, totalEvalUsd]),
    ]);
    final totalPurchaseUsd = _firstPositiveNullable([
      foreignSummary == null
          ? null
          : _nullableNum(foreignSummary.purchaseAmountSum),
      _sumNullable(
        positions.map((p) => p.avgPrice * (double.tryParse(p.qty) ?? 0)),
      ),
    ]);
    final unrealizedPnlUsd = _firstFinite([
      foreignSummary == null
          ? double.nan
          : _num(foreignSummary.evalPnlAmountSum),
      positions.fold<double>(0, (sum, p) => sum + p.pnlUsd),
    ]);

    final totalDepositKrw = _firstPositiveNullable([
      wonSummary == null ? null : _nullableNum(wonSummary.totalDepositAmount),
      wonSummary == null ? null : _nullableNum(wonSummary.depositAmount),
      wonCashRow == null ? null : _nullableNum(wonCashRow.foreignEvalKrwAmount),
    ]);
    final cashKrw = totalDepositKrw;
    final totalEvalKrw = _firstPositiveNullable([
      wonSummary == null ? null : _nullableNum(wonSummary.foreignEvalTotal),
      wonSummary == null ? null : _nullableNum(wonSummary.evalAmountSumKrw),
      wonSummary == null ? null : _nullableNum(wonSummary.evalAmountSum),
      _sumNullable(positions.map((p) => p.evalKrw)),
    ]);
    final totalPurchaseKrw = _firstPositiveNullable([
      wonSummary == null ? null : _nullableNum(wonSummary.purchaseAmountSumKrw),
      wonSummary == null ? null : _nullableNum(wonSummary.purchaseAmountSum),
      _sumNullable(
        positions.map((p) {
          final qty = double.tryParse(p.qty) ?? 0;
          final krwEval = p.evalKrw;
          final usdEval = p.evalUsd;
          final costUsd = p.avgPrice * qty;
          if (krwEval != null && usdEval > 0 && costUsd > 0) {
            return costUsd * (krwEval / usdEval);
          }
          return null;
        }),
      ),
    ]);
    final unrealizedPnlKrw = _firstFiniteNullable([
      wonSummary == null ? null : _nullableNum(wonSummary.totalEvalPnlAmount),
      wonSummary == null ? null : _nullableNum(wonSummary.evalPnlAmountSum),
      _sumNullable(positions.map((p) => p.pnlKrw)),
    ]);
    final totalAssetsKrw = _firstPositiveNullable([
      wonSummary == null ? null : _nullableNum(wonSummary.totalAssetsAmount),
      wonSummary == null
          ? null
          : _nullableNum(wonSummary.totalForeignBalanceSum),
      _sumNullable([cashKrw, totalEvalKrw]),
    ]);
    final cmaAmountKrw =
        assets?.cmaAmountKrw ??
        (wonSummary == null ? null : _nullableNum(wonSummary.cmaEvalAmount));
    final unrealizedPnlPct = _firstFiniteNullable([
      wonSummary == null ? null : _nullableNum(wonSummary.evalEarningRate),
      foreignSummary == null
          ? null
          : _nullableNum(foreignSummary.evalEarningRate),
      if (totalPurchaseKrw != null &&
          totalPurchaseKrw > 0 &&
          unrealizedPnlKrw != null)
        (unrealizedPnlKrw / totalPurchaseKrw) * 100,
      if (totalPurchaseUsd != null && totalPurchaseUsd > 0)
        (unrealizedPnlUsd / totalPurchaseUsd) * 100,
    ]);

    return AccountBalance(
      cashUsd: cashUsd,
      cashUsdVerified: usdCashRow != null || _requiredClient.isMock,
      usdKrwReferenceRate: _usdReferenceRate(foreign) ?? _usdReferenceRate(won),
      totalEvalUsd: totalEvalUsd,
      // Do not certify a computed fallback or let a malformed, filtered-out
      // quantity make the remaining rows appear complete.
      reportedStockTotalUsd:
          foreign.positions.every(
            (p) => exactShares(p.reportedQty, allowZero: true) != null,
          )
          ? foreignSummary?.reportedForeignEvalTotal ??
                foreignSummary?.reportedEvalAmountSum
          : null,
      totalAssetsUsd: totalAssetsUsd,
      rpAmountKrw: assets?.rpAmountKrw,
      foreignRpAmountKrw: assets?.foreignRpAmountKrw,
      cmaAmountKrw: cmaAmountKrw,
      accountTotalAssetsKrw: assets?.totalAssetsKrw,
      rpIncludesPromissoryNotes: assets?.includesPromissoryNotes ?? false,
      notices: [
        ...notices,
        if (usdCashRow == null && !_requiredClient.isMock)
          'USD 예수금 통화별 조회 미확인 — 총예수금이나 RP를 USD 현금으로 대체하지 않습니다.',
      ],
      unrealizedPnlUsd: unrealizedPnlUsd,
      cashKrw: cashKrw,
      totalEvalKrw: totalEvalKrw,
      unrealizedPnlKrw: unrealizedPnlKrw,
      totalAssetsKrw: totalAssetsKrw,
      totalPurchaseUsd: totalPurchaseUsd,
      totalPurchaseKrw: totalPurchaseKrw,
      totalDepositUsd: totalDepositUsd,
      totalDepositKrw: totalDepositKrw,
      unrealizedPnlPct: unrealizedPnlPct,
      positions: positions,
    );
  }

  KisPresentBalanceSummary? _firstPresentSummary(Object? output) {
    final rows = _outputRows(output);
    if (rows.isEmpty) return null;
    return KisPresentBalanceSummary.fromJson(rows.first);
  }

  List<Map<String, dynamic>> _outputRows(Object? output) {
    if (output is Map<String, dynamic>) return [output];
    if (output is List) {
      return output.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  double? _usdReferenceRate(_PresentBalanceRaw data) {
    final usd = _currencyRow(data.currencies, 'USD');
    final rate = _nullableNum(usd?.firstExchangeRate);
    return rate != null && rate > 0 ? rate : null;
  }

  KisPresentBalanceCurrency? _currencyRow(
    List<KisPresentBalanceCurrency> rows,
    String currency,
  ) {
    final normalized = currency.trim().toUpperCase();
    for (final row in rows) {
      if (row.currency.trim().toUpperCase() == normalized) return row;
    }
    return null;
  }

  String? _presentExchangeCode(KisPresentBalancePosition p) {
    final direct = p.exchangeCode.trim().toUpperCase();
    if (direct.isNotEmpty && direct != '0') return direct;
    final linked = p.linkedExchangeCode.trim().toUpperCase();
    if (linked.isNotEmpty && linked != '0') return linked;
    final market = p.marketName.trim();
    if (market.contains('나스닥')) return ExchangeCode.nasd;
    if (market.contains('뉴욕')) return ExchangeCode.nyse;
    if (market.contains('아멕스')) return ExchangeCode.amex;
    return null;
  }

  double _num(String? raw) => _nullableNum(raw) ?? 0;

  void _validatePresentBalancePayload(_PresentBalanceRaw raw) {
    if (raw.summary == null &&
        raw.currencies.isEmpty &&
        raw.positions.isEmpty) {
      throw const ParseError('KIS 잔고 응답에 요약·현금·보유종목 데이터가 없습니다');
    }
    for (final position in raw.positions) {
      final symbol = position.symbol.trim().toUpperCase();
      final qty = _requiredNonNegativeDouble(position.qty, 'KIS 보유수량($symbol)');
      if (qty > 0 && symbol.isEmpty) {
        throw const ParseError('KIS 잔고 응답의 보유종목 코드가 비어 있습니다');
      }
    }
    final summary = raw.summary;
    if (summary != null &&
        [
          summary.totalAssetsAmount,
          summary.totalDepositAmount,
          summary.foreignEvalTotal,
          summary.evalAmountSum,
        ].every((value) => _optionalFiniteDouble(value) == null)) {
      throw const ParseError('KIS 잔고 요약의 필수 금액 필드가 모두 손상됐습니다');
    }
  }

  double? _nullableNum(String? raw) {
    if (raw == null) return null;
    final normalized = raw.replaceAll(',', '').trim();
    if (normalized.isEmpty) return null;
    final value = double.tryParse(normalized);
    return value != null && value.isFinite ? value : null;
  }

  double _firstPositive(List<double> values) {
    for (final value in values) {
      if (value.isFinite && value > 0) return value;
    }
    return values.firstWhere((value) => value.isFinite, orElse: () => 0);
  }

  double _firstFinite(List<double> values) =>
      values.firstWhere((value) => value.isFinite, orElse: () => 0);

  double? _firstPositiveNullable(List<double?> values) {
    for (final value in values) {
      if (value != null && value.isFinite && value > 0) return value;
    }
    return values.firstWhere(
      (value) => value != null && value.isFinite,
      orElse: () => null,
    );
  }

  double? _firstFiniteNullable(List<double?> values) => values.firstWhere(
    (value) => value != null && value.isFinite,
    orElse: () => null,
  );

  double? _sumNullable(Iterable<double?> values) {
    var hasValue = false;
    var sum = 0.0;
    for (final value in values) {
      if (value == null || !value.isFinite) continue;
      hasValue = true;
      sum += value;
    }
    return hasValue ? sum : null;
  }

  String _orderSide(String code) => switch (code) {
    '01' => 'sell',
    '02' => 'buy',
    _ => throw const ParseError('KIS 매매 방향을 확인할 수 없습니다.'),
  };

  FilledOrder _mapFilled(KisCcnlOutput o) => FilledOrder(
    orderNo: o.odno,
    symbol: o.ovrsStkSymb,
    exchange: o.ovrsExcgCd,
    side: _orderSide(o.sllBuyDvsnCd),
    ordQty: o.ordQty,
    filledQty: o.ftOrdQty,
    filledPrice: _requiredPositiveDouble(o.ftCcldUnpr, 'KIS 체결가격'),
    orderTime: o.ordTmd,
    tradingDate: o.ordDt,
  );

  Map<String, dynamic> _firstOutputMap(Object? output) {
    if (output is Map<String, dynamic>) return output;
    if (output is List && output.isNotEmpty) {
      final first = output.first;
      if (first is Map<String, dynamic>) return first;
    }
    return const {};
  }

  double _requiredOutputDouble(
    Map<String, dynamic> output,
    List<String> keys,
    String label, {
    bool allowZero = false,
  }) {
    for (final key in keys) {
      final raw = output[key];
      if (raw == null || raw.toString().trim().isEmpty) continue;
      final value = _optionalFiniteDouble(raw.toString());
      if (value != null && (allowZero ? value >= 0 : value > 0)) return value;
    }
    throw ParseError('$label 응답이 없거나 유효하지 않습니다');
  }

  int _requiredOutputInt(
    Map<String, dynamic> output,
    List<String> keys,
    String label,
  ) {
    for (final key in keys) {
      final raw = output[key];
      if (raw == null || raw.toString().trim().isEmpty) continue;
      final value = int.tryParse(raw.toString().replaceAll(',', '').trim());
      if (value != null && value >= 0) return value;
    }
    throw ParseError('$label 응답이 없거나 유효하지 않습니다');
  }

  double _requiredPositiveDouble(String? raw, String label) {
    final value = _optionalFiniteDouble(raw);
    if (value == null || value <= 0) {
      throw ParseError('$label 응답이 없거나 0 이하입니다');
    }
    return value;
  }

  double _requiredNonNegativeDouble(String? raw, String label) {
    final value = _optionalFiniteDouble(raw);
    if (value == null || value < 0) {
      throw ParseError('$label 응답이 없거나 음수입니다');
    }
    return value;
  }

  double _requiredFiniteDouble(String? raw, String label) {
    final value = _optionalFiniteDouble(raw);
    if (value == null) throw ParseError('$label 응답이 유효한 숫자가 아닙니다');
    return value;
  }

  double? _optionalFiniteDouble(String? raw) {
    if (raw == null) return null;
    final normalized = raw.replaceAll(',', '').trim();
    if (normalized.isEmpty) return null;
    final value = double.tryParse(normalized);
    return value != null && value.isFinite ? value : null;
  }

  String _quoteExchangeCode(String exchange) {
    switch (exchange.trim().toUpperCase()) {
      case ExchangeCode.nyse:
        return 'NYS';
      case ExchangeCode.amex:
        return 'AMS';
      case ExchangeCode.nasd:
      default:
        return 'NAS';
    }
  }
}

class _PresentBalanceRaw {
  const _PresentBalanceRaw({
    required this.positions,
    required this.currencies,
    required this.summary,
  });

  final List<KisPresentBalancePosition> positions;
  final List<KisPresentBalanceCurrency> currencies;
  final KisPresentBalanceSummary? summary;
}

List<String> kisBalanceExchangeCodes({required bool isMock}) =>
    isMock ? const ['NASD', 'NYSE', 'AMEX'] : const ['NASD'];

Map<String, String> buildKisBalanceInquireParams({
  required String accountNo,
  required String accountProductCode,
  required String exchange,
  required String currency,
  String ctxAreaFk200 = '',
  String ctxAreaNk200 = '',
}) {
  return {
    'CANO': accountNo,
    'ACNT_PRDT_CD': accountProductCode,
    'OVRS_EXCG_CD': exchange.trim().toUpperCase(),
    'TR_CRCY_CD': currency.trim().toUpperCase(),
    'CTX_AREA_FK200': ctxAreaFk200,
    'CTX_AREA_NK200': ctxAreaNk200,
  };
}

Map<String, String> buildKisPresentBalanceInquireParams({
  required String accountNo,
  required String accountProductCode,
  required String wcrcFrcrDvsnCd,
  required String nationCode,
  required String marketCode,
  required String inquiryDivisionCode,
}) {
  return {
    'CANO': accountNo,
    'ACNT_PRDT_CD': accountProductCode,
    'WCRC_FRCR_DVSN_CD': wcrcFrcrDvsnCd.trim(),
    'NATN_CD': nationCode.trim(),
    'TR_MKET_CD': marketCode.trim(),
    'INQR_DVSN_CD': inquiryDivisionCode.trim(),
  };
}

Map<String, String> buildKisNccsInquireParams({
  required String accountNo,
  required String accountProductCode,
  required String exchange,
  required String sortSequence,
  String ctxAreaFk200 = '',
  String ctxAreaNk200 = '',
}) {
  return {
    'CANO': accountNo,
    'ACNT_PRDT_CD': accountProductCode,
    'OVRS_EXCG_CD': exchange.trim().toUpperCase(),
    'SORT_SQN': sortSequence.trim().toUpperCase(),
    'CTX_AREA_FK200': ctxAreaFk200,
    'CTX_AREA_NK200': ctxAreaNk200,
  };
}

Map<String, String> buildKisCcnlInquireParams({
  required String accountNo,
  required String accountProductCode,
  required bool isMock,
  required String fromDate,
  required String toDate,
  String side = '00',
  String executionType = '00',
  String sortSequence = 'DS',
  String ctxAreaFk200 = '',
  String ctxAreaNk200 = '',
}) {
  return {
    'CANO': accountNo,
    'ACNT_PRDT_CD': accountProductCode,
    'PDNO': isMock ? '' : '%',
    'ORD_STRT_DT': fromDate,
    'ORD_END_DT': toDate,
    'SLL_BUY_DVSN': isMock ? '00' : side.trim().toUpperCase(),
    'CCLD_NCCS_DVSN': isMock ? '00' : executionType.trim().toUpperCase(),
    'OVRS_EXCG_CD': isMock ? '' : '%',
    'SORT_SQN': isMock ? '' : sortSequence.trim().toUpperCase(),
    'ORD_DT': '',
    'ORD_GNO_BRNO': '',
    'ODNO': '',
    'CTX_AREA_FK200': ctxAreaFk200,
    'CTX_AREA_NK200': ctxAreaNk200,
  };
}

String kisOrderDivision({required bool isMock, required String method}) {
  final normalized = method.trim().toUpperCase();
  final realOrderDivision = switch (normalized) {
    'LOC' => '34',
    'MOC' => '33',
    'LOO' => '32',
    'MOO' => '31',
    'LIMIT' || 'LMT' || '00' => '00',
    _ => throw ArgumentError.value(
      method,
      'method',
      'unsupported KIS order method',
    ),
  };
  if (isMock && (normalized == 'MOC' || normalized == 'MOO')) {
    throw ArgumentError.value(
      method,
      'method',
      'KIS mock requires a limit price',
    );
  }
  return isMock ? '00' : realOrderDivision;
}

String kisOrderTrId({
  required bool isMock,
  required String exchange,
  required String side,
}) {
  final normalizedExchange = exchange.trim().toUpperCase();
  final normalizedSide = side.trim().toLowerCase();
  final realTrId = switch (normalizedSide) {
    'buy' => switch (normalizedExchange) {
      'NASD' || 'NYSE' || 'AMEX' => TrIds.buyReal,
      'SEHK' => 'TTTS1002U',
      'SHAA' => 'TTTS0202U',
      'SZAA' => 'TTTS0305U',
      'TKSE' => 'TTTS0308U',
      'HASE' || 'VNSE' => 'TTTS0311U',
      _ => throw ArgumentError.value(
        exchange,
        'exchange',
        'unsupported KIS overseas exchange',
      ),
    },
    'sell' => switch (normalizedExchange) {
      'NASD' || 'NYSE' || 'AMEX' => TrIds.sellReal,
      'SEHK' => 'TTTS1001U',
      'SHAA' => 'TTTS1005U',
      'SZAA' => 'TTTS0304U',
      'TKSE' => 'TTTS0307U',
      'HASE' || 'VNSE' => 'TTTS0310U',
      _ => throw ArgumentError.value(
        exchange,
        'exchange',
        'unsupported KIS overseas exchange',
      ),
    },
    _ => throw ArgumentError.value(side, 'side', 'side must be buy or sell'),
  };
  if (!isMock) return realTrId;
  if (realTrId == TrIds.sellReal) return TrIds.sellMock;
  if (realTrId == TrIds.buyReal) return TrIds.buyMock;
  return 'V${realTrId.substring(1)}';
}

class KisOrderRequestPreview {
  const KisOrderRequestPreview({
    required this.endpoint,
    required this.trId,
    required this.environment,
    required this.side,
    required this.requestBody,
    required this.validationErrors,
  });

  final String endpoint;
  final String trId;
  final String environment;
  final String side;
  final Map<String, dynamic> requestBody;
  final List<String> validationErrors;

  bool get isValid => validationErrors.isEmpty;
}

bool isValidKisSymbol(String symbol) {
  return RegExp(r'^[A-Z0-9][A-Z0-9.\-]{0,11}$').hasMatch(symbol);
}

KisOrderRequestPreview buildKisOrderRequestPreview({
  required KisConfig? config,
  required String symbol,
  required String exchange,
  required String side,
  required String qty,
  required String price,
  String method = 'LOC',
}) {
  final normalizedSide = side.toLowerCase();
  final normalizedSymbol = symbol.trim().toUpperCase();
  final trimmedExchange = exchange.trim().toUpperCase();
  final trimmedQty = qty.trim();
  final trimmedPrice = price.trim();
  final errors = <String>[];

  if (config?.isConfigured != true) {
    errors.add('KIS 설정이 필요합니다');
  }
  if (config != null && !config.isMock) {
    errors.add('모의 Dry-run은 mock 환경에서만 허용됩니다');
  }
  if (normalizedSymbol.isEmpty) {
    errors.add('종목 코드가 필요합니다');
  } else if (!isValidKisSymbol(normalizedSymbol)) {
    errors.add('종목 코드는 영문/숫자/./- 조합이어야 합니다');
  }
  if (trimmedExchange.isEmpty) {
    errors.add('거래소 코드가 필요합니다');
  }
  final qtyValue = int.tryParse(trimmedQty);
  if (qtyValue == null || qtyValue <= 0) {
    errors.add('수량은 양수 정수여야 합니다');
  } else if (qtyValue > 1000000) {
    errors.add('수량이 허용 범위를 초과했습니다');
  }
  final priceValue = double.tryParse(trimmedPrice);
  if (priceValue == null || !priceValue.isFinite || priceValue <= 0) {
    errors.add('가격은 양수여야 합니다');
  } else if (priceValue > 1000000) {
    errors.add('가격이 허용 범위를 초과했습니다');
  }
  if (normalizedSide != 'buy' && normalizedSide != 'sell') {
    errors.add('매수/매도 구분이 필요합니다');
  }

  final isBuy = normalizedSide == 'buy';
  final isMock = config?.isMock ?? true;
  var trId = '';
  if (normalizedSide == 'buy' || normalizedSide == 'sell') {
    try {
      trId = kisOrderTrId(
        isMock: isMock,
        exchange: trimmedExchange,
        side: normalizedSide,
      );
    } on ArgumentError {
      errors.add('지원하지 않는 해외 거래소 코드입니다');
    }
  }
  var ordDvsn = '';
  try {
    ordDvsn = kisOrderDivision(isMock: isMock, method: method);
  } on ArgumentError {
    errors.add(
      isMock && {'MOC', 'MOO'}.contains(method.toUpperCase())
          ? 'KIS 모의투자는 시장가 주문을 지원하지 않습니다.'
          : '지원하지 않는 주문 방식입니다',
    );
  }

  final normalizedConfig = config?.normalized;
  final req = KisOrderRequest(
    cano: normalizedConfig?.accountNo ?? '',
    acntPrdtCd: normalizedConfig?.accountProductCode ?? '',
    ovrsExcgCd: trimmedExchange,
    pdno: normalizedSymbol,
    ordQty: trimmedQty,
    ovrsOrdUnpr: trimmedPrice,
    sllType: isBuy ? '' : '00',
    ordDvsn: ordDvsn,
  );

  return KisOrderRequestPreview(
    endpoint: KisEndpoints.orderSubmit,
    trId: trId,
    environment: config?.environment ?? '-',
    side: normalizedSide,
    requestBody: req.toJson(),
    validationErrors: errors,
  );
}
