import '../account/account_models.dart';

/// 앱이 지원하는 증권사(브로커). 계좌 운용 화면 전체가 이 단위로 스위칭된다.
enum BrokerId { kis, kiwoom }

String maskedBrokerAccount(String? accountNo) {
  final value = accountNo?.trim() ?? '';
  if (value.isEmpty) return '-';
  if (value.length <= 4) return '****';
  return '****${value.substring(value.length - 4)}';
}

extension OrderAccountDisplay on BrokerAccountRepository {
  bool get isPaperWallet => accountNo == 'PAPER-${brokerId.storageKey}';
  String get orderEnvironmentLabel => isPaperWallet
      ? '페이퍼'
      : isMock
      ? '모의'
      : '실전';

  /// The KIS mock API accepts ordinary limits (00) for LOC candidates.
  /// Paper fills and the live exchange keep the requested method.
  String displayedMethod(String requested) =>
      brokerId == BrokerId.kis && isMock && !isPaperWallet && requested == 'LOC'
      ? '지정가'
      : requested;

  String get orderAccountLabel =>
      isPaperWallet ? '가상 지갑' : maskedBrokerAccount(accountNo);
}

extension BrokerIdX on BrokerId {
  /// 영속화·스토리지 스코프 키. 절대 변경 금지(저장된 데이터의 스코프가 깨진다).
  String get storageKey => name;

  String get displayName => switch (this) {
    BrokerId.kis => '한국투자증권',
    BrokerId.kiwoom => '키움증권',
  };

  String get shortName => switch (this) {
    BrokerId.kis => '한투',
    BrokerId.kiwoom => '키움',
  };

  static BrokerId? tryParse(String? value) {
    for (final id in BrokerId.values) {
      if (id.name == value) return id;
    }
    return null;
  }
}

/// 브로커 계좌 접근 계약. 반환 타입은 전부 브로커 중립 도메인 모델
/// (lib/domain/account/account_models.dart)이며, 시그니처는 기존
/// KisRepository의 공개 메서드를 그대로 승격한 것이다 — KIS 구현은
/// 본문 수정 없이 `implements`만 추가하면 된다.
abstract interface class BrokerAccountRepository {
  BrokerId get brokerId;
  bool get isMock;
  String get accountNo;

  Future<AccountBalance> getBalance();
  Future<List<PendingOrder>> getPendingOrders();
  Future<List<FilledOrder>> getFilledOrders({
    required String fromDate,
    required String toDate,
  });
  Future<CurrentPrice> getCurrentPrice({
    required String symbol,
    required String exchange,
  });
  Future<double> getUsdKrwRate();
  Future<OrderableAmount> getOrderableAmount({
    required String symbol,
    required String exchange,
    required String price,
  });
  Future<OrderSubmitResult> submitOrder({
    required String symbol,
    required String exchange,
    required String side, // 'buy' | 'sell'
    required String qty,
    required String price,
    String method = 'LOC',
  });
  Future<CancelResult> cancelOrder({
    required String orderNo,
    required String symbol,
    required String exchange,
    required String qty,
    required String price,
  });
}
