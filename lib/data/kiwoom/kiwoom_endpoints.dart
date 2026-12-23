/// Official Kiwoom-Securities/Kiwoom-REST-API spec, commit
/// 953e5dbff123f437ab4d11a78a95191a685eb51f (checked 2026-10-04).
/// US REST queries and mutations both use POST. Account is bound to the token.
class KiwoomEndpoints {
  KiwoomEndpoints._();
  static const tokenIssue = '/oauth2/token';
  static const tokenRevoke = '/oauth2/revoke';
  static const usOrderSubmit = '/api/us/ordr';
  static const usOrderModify = '/api/us/ordr';
  static const usOrderCancel = '/api/us/ordr';
  static const usOrderableQty = '/api/us/ordr';
  static const usCurrentPrice = '/api/us/mrkcond';
  static const usOrderBook10 = '/api/us/mrkcond';
  static const usDailyExecutions = '/api/us/mrkcond';
  static const usDailyChart = '/api/us/mrkcond';
  static const usFxRate = '/api/us/exchange';
  static const balanceInquire = '/api/us/acnt';
  static const depositInquire = '/api/us/acnt';
  static const pendingOrderInquire = '/api/us/acnt';
  static const filledOrderInquire = '/api/us/acnt';
}

class KiwoomTrIds {
  KiwoomTrIds._();
  static const tokenIssue = 'au10001';
  static const tokenRevoke = 'au10002';
  static const usBuy = 'ust20000';
  static const usSell = 'ust20001';
  static const usModify = 'ust20002';
  static const usCancel = 'ust20003';
  static const usOrderableQty = 'ust31490';
  static const usCurrentPrice = 'usa20100';
  static const usOrderBook10 = 'usa20101';
  static const usDailyExecutions = 'usa20151';
  static const usDailyChart = 'usa20590';
  static const usFxRate = 'ust31301';
  static const usBalance = 'ust21070';
  static const usDeposit = 'ust21110';
  static const usPendingOrders = 'ust21050';
  static const usFilledOrders = 'ust21180';
  static const usTransactions = 'ust21100';
}

class KiwoomPagingHeaders {
  KiwoomPagingHeaders._();
  static const contYn = 'cont-yn';
  static const nextKey = 'next-key';
}

class KiwoomBaseUrl {
  KiwoomBaseUrl._();
  static const real = 'https://api.kiwoom.com';
  static const mock = 'https://mockapi.kiwoom.com';
}

/// Contract is implemented; broker sandbox/device E2E is still outstanding.
/// This is deliberately NOT enabled by offline fixture tests.
const bool kiwoomUsOrderSpecVerified = false;
