class KisHashkey {
  KisHashkey._();

  /// KIS hashkey는 로컬 HMAC이 아니라 `/uapi/hashkey` 응답의 `HASH` 값이다.
  ///
  /// 현재 공식 샘플은 해외주식 주문 POST에서 hashkey 설정 호출을 생략한다.
  /// 잘못 계산한 hashkey를 보내면 실계좌 주문 API가 거부될 수 있으므로
  /// 기본 주문 요청에는 hashkey header를 넣지 않는다.
  static const bool requiredForOverseasOrder = false;
}
