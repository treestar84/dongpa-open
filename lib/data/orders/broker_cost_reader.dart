import '../../core/error.dart';
import '../../domain/orders/broker_order_outcome.dart';
import '../kis/kis_repository.dart';
import '../kis/kis_endpoints.dart';
import '../../core/trading_date.dart';
import '../../domain/orders/broker_cost_statement.dart';
import '../kis/kis_client.dart';
import '../kiwoom/kiwoom_client.dart';
import '../kiwoom/kiwoom_endpoints.dart';

abstract interface class BrokerCostReader {
  Future<List<BrokerCostRow>> fetch(String date);
  Future<List<BrokerOrderOutcome>> fetchOutcomes(String date);
}

class KisCostReader implements BrokerCostReader {
  const KisCostReader(this.client);
  final KisClient client;
  @override
  Future<List<BrokerOrderOutcome>> fetchOutcomes(String date) async {
    parseTradingDate(date);
    if (client.isMock) throw const BusinessError('실제 주문 종료 증거만 조회합니다.');
    final page = await client.getPaged(
      KisEndpoints.ccnlInquire,
      trId: 'TTTS3035R',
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
      throw const BusinessError('주문 종료 조회 성공 코드 누락');
    }
    return _outcomeDate(
      page.rows.map(kisOrderOutcome).whereType<BrokerOrderOutcome>().toList(),
      date,
    );
  }

  @override
  Future<List<BrokerCostRow>> fetch(String date) async {
    parseTradingDate(date);
    if (client.isMock) {
      throw const BusinessError('KIS 비용 거래내역의 모의 계약이 확인되지 않았습니다.');
    }
    final result = await client.getPaged(
      '/uapi/overseas-stock/v1/trading/inquire-period-trans',
      trId: 'CTOS4001R',
      baseParams: {
        'CANO': client.accountNo,
        'ACNT_PRDT_CD': client.accountProductCode,
        'ERLM_STRT_DT': date,
        'ERLM_END_DT': date,
        'OVRS_EXCG_CD': 'AMEX',
        'PDNO': 'SOXL',
        'SLL_BUY_DVSN_CD': '00',
        'LOAN_DVSN_CD': '',
        'CTX_AREA_FK100': '',
        'CTX_AREA_NK100': '',
      },
      arrayKey: 'output1',
      contextSize: 100,
    );
    if (result.bodies.any((b) => b['rt_cd'] != '0')) {
      throw const BusinessError('KIS 비용 조회 성공 코드 누락');
    }
    return _validateDate(result.rows.map(BrokerCostRow.fromKis).toList(), date);
  }
}

class KiwoomCostReader implements BrokerCostReader {
  const KiwoomCostReader(this.client);
  final KiwoomClient client;
  @override
  Future<List<BrokerOrderOutcome>> fetchOutcomes(String date) async {
    parseTradingDate(date);
    final page = await client.queryPaged(
      KiwoomEndpoints.filledOrderInquire,
      apiId: KiwoomTrIds.usFilledOrders,
      body: {'strt_dt': date, 'end_dt': date, 'slby_tp': '0'},
    );
    return _outcomeDate(
      page.rows
          .map(kiwoomOrderOutcome)
          .whereType<BrokerOrderOutcome>()
          .toList(),
      date,
    );
  }

  @override
  Future<List<BrokerCostRow>> fetch(String date) async {
    parseTradingDate(date);
    final result = await client.queryPaged(
      KiwoomEndpoints.filledOrderInquire,
      apiId: KiwoomTrIds.usTransactions,
      body: {
        'strt_dt': date,
        'end_dt': date,
        'tp': '3',
        'stex_tp': 'NA',
        'stk_cd': 'SOXL',
        'krw_repl_skip_yn': 'N',
      },
      arrayKey: 'result_list',
    );
    return _validateDate(
      result.rows.map(BrokerCostRow.fromKiwoom).toList(),
      date,
    );
  }
}

List<BrokerCostRow> _validateDate(List<BrokerCostRow> rows, String date) {
  if (rows.any((r) => r.date != date)) {
    throw const BusinessError('비용 거래일이 조회일과 다릅니다. 결제일/거래일을 확인하세요.');
  }
  return rows;
}

List<BrokerOrderOutcome> _outcomeDate(
  List<BrokerOrderOutcome> rows,
  String date,
) {
  if (rows.any((r) => r.date != date) ||
      rows.map((r) => '${r.date}:${r.orderNo}:${r.side}').toSet().length !=
          rows.length) {
    throw const BusinessError('종료 증거의 날짜가 다르거나 중복되었습니다.');
  }
  return rows;
}
