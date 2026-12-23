import '../broker/broker_types.dart';

class KisConfig {
  const KisConfig({
    required this.environment,
    required this.appkey,
    required this.appsecret,
    required this.accountNo,
    required this.accountProductCode,
    this.htsId = '',
  });

  final String environment; // 'mock' | 'real'
  final String appkey;
  final String appsecret;
  final String accountNo;
  final String accountProductCode;
  final String htsId;

  bool get isMock => environment == 'mock';

  KisConfig get normalized {
    final parts = normalizeKisAccountParts(
      accountNo: accountNo,
      accountProductCode: accountProductCode,
    );
    return KisConfig(
      environment: environment.trim(),
      appkey: appkey.trim(),
      appsecret: appsecret.trim(),
      accountNo: parts.accountNo,
      accountProductCode: parts.accountProductCode,
      htsId: htsId.trim(),
    );
  }

  bool get isConfigured {
    final n = normalized;
    return const {'mock', 'real'}.contains(n.environment) &&
        n.appkey.isNotEmpty &&
        n.appsecret.isNotEmpty &&
        RegExp(r'^\d{8}$').hasMatch(n.accountNo) &&
        RegExp(r'^\d{2}$').hasMatch(n.accountProductCode);
  }

  String get accountMask => maskedBrokerAccount(normalized.accountNo);
}

class KisAccountParts {
  const KisAccountParts({
    required this.accountNo,
    required this.accountProductCode,
  });

  final String accountNo;
  final String accountProductCode;
}

KisAccountParts normalizeKisAccountParts({
  required String accountNo,
  required String accountProductCode,
}) {
  final rawNo = accountNo.trim();
  final rawProduct = accountProductCode.trim();
  final hyphenated = RegExp(r'^(\d{8})-(\d{2})$').firstMatch(rawNo);
  if (hyphenated != null) {
    return KisAccountParts(
      accountNo: hyphenated.group(1)!,
      accountProductCode: hyphenated.group(2)!,
    );
  }

  if (RegExp(r'^\d{10}$').hasMatch(rawNo)) {
    return KisAccountParts(
      accountNo: rawNo.substring(0, 8),
      accountProductCode: rawNo.substring(8, 10),
    );
  }

  return KisAccountParts(accountNo: rawNo, accountProductCode: rawProduct);
}
