import '../broker/broker_types.dart';

/// 키움증권 REST OpenAPI 설정.
///
/// 발급: https://openapi.kiwoom.com (API 사용신청 → appkey/secretkey)
/// 실전 도메인 api.kiwoom.com, 모의 도메인 mockapi.kiwoom.com.
class KiwoomConfig {
  const KiwoomConfig({
    required this.environment,
    required this.appkey,
    required this.secretkey,
    required this.accountNo,
  });

  final String environment; // 'mock' | 'real'
  final String appkey;
  final String secretkey;
  final String accountNo;

  bool get isMock => environment == 'mock';

  KiwoomConfig get normalized => KiwoomConfig(
    environment: environment.trim(),
    appkey: appkey.trim(),
    secretkey: secretkey.trim(),
    accountNo: accountNo.trim().replaceAll('-', ''),
  );

  bool get isConfigured {
    final n = normalized;
    return const {'mock', 'real'}.contains(n.environment) &&
        n.appkey.isNotEmpty &&
        n.secretkey.isNotEmpty &&
        n.accountNo.isNotEmpty;
  }

  String get accountMask => maskedBrokerAccount(normalized.accountNo);
}
