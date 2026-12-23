class KisEndpoints {
  KisEndpoints._();

  static const balanceInquire =
      '/uapi/overseas-stock/v1/trading/inquire-balance';
  static const presentBalanceInquire =
      '/uapi/overseas-stock/v1/trading/inquire-present-balance';
  static const accountAssetsInquire =
      '/uapi/domestic-stock/v1/trading/inquire-account-balance';
  static const nccsInquire = '/uapi/overseas-stock/v1/trading/inquire-nccs';
  static const ccnlInquire = '/uapi/overseas-stock/v1/trading/inquire-ccnl';
  static const orderableInquire =
      '/uapi/overseas-stock/v1/trading/inquire-psamount';
  static const currentPrice = '/uapi/overseas-price/v1/quotations/price';
  static const priceDetail = '/uapi/overseas-price/v1/quotations/price-detail';
  static const overseasDailyPrice =
      '/uapi/overseas-price/v1/quotations/dailyprice';
  static const inquireSearch =
      '/uapi/overseas-price/v1/quotations/inquire-search';
  static const searchInfo = '/uapi/overseas-price/v1/quotations/search-info';
  static const orderSubmit = '/uapi/overseas-stock/v1/trading/order';
  static const orderCancel = '/uapi/overseas-stock/v1/trading/order-rvsecncl';
  static const reservationInquire =
      '/uapi/overseas-stock/v1/trading/order-resv-list';
  static const reservationSubmit = '/uapi/overseas-stock/v1/trading/order-resv';
  static const tokenIssue = '/oauth2/tokenP';
  static const hashkey = '/uapi/hashkey';
}

class TrIds {
  TrIds._();

  // 미국 예약 조회는 실전 전용. 접수번호와 실제 주문번호를 구분한다.
  static const reservationInquireReal = 'TTTT3039R';
  static const reservationBuyReal = 'TTTT3014U';
  static const reservationSellReal = 'TTTT3016U';
  static const reservationBuyMock = 'VTTT3014U';
  static const reservationSellMock = 'VTTT3016U';

  // 잔고 조회
  static const balanceMock = 'VTTS3012R';
  static const balanceReal = 'TTTS3012R';

  // 체결기준 현재잔고 조회
  static const presentBalanceMock = 'VTRP6504R';
  static const presentBalanceReal = 'CTRP6504R';

  // 투자계좌자산현황조회 (실전 전용, 결제기준).
  static const accountAssetsReal = 'CTRP6548R';

  // 미체결 전용 API는 실전만 지원한다. 모의는 주문체결내역의 nccs_qty를 조회한다.
  static const nccsReal = 'TTTS3018R';

  // 체결 내역 조회
  static const ccnlMock = 'VTTS3035R';
  static const ccnlReal = 'TTTS3035R';

  // 주문 가능 금액
  static const orderableMock = 'VTTS3007R';
  static const orderableReal = 'TTTS3007R';

  // 해외주식 현재가
  static const overseasPrice = 'HHDFS00000300';

  // 해외주식 현재가상세
  static const overseasPriceDetail = 'HHDFS76200200';

  // 해외주식 기간별시세
  static const overseasDailyPrice = 'HHDFS76240000';

  // 해외주식 조건검색
  static const inquireSearch = 'HHDFS76410000';

  // 해외주식 상품기본정보
  static const searchInfo = 'CTPF1702R';

  // 매수 주문
  static const buyMock = 'VTTT1002U';
  static const buyReal = 'TTTT1002U';

  // 미국 매도 주문
  // KIS v1_해외주식-001의 모의 TR ID 및 tr_id 헤더 표 기준.
  static const sellMock = 'VTTT1001U';
  static const sellReal = 'TTTT1006U';

  // 주문 취소
  static const cancelMock = 'VTTT1004U';
  static const cancelReal = 'TTTT1004U';
}

class KisBaseUrl {
  KisBaseUrl._();

  static const mock = 'https://openapivts.koreainvestment.com:29443';
  static const real = 'https://openapi.koreainvestment.com:9443';
}

// 해외 거래소 코드
class ExchangeCode {
  ExchangeCode._();

  static const nasd = 'NASD'; // 실전: US 전 종목
  static const nyse = 'NYSE';
  static const amex = 'AMEX';
  static const all = '%'; // inquire-ccnl 전체
}
