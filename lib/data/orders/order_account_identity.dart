import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/error.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/order_account_scope.dart';

class OrderAccountIdentity {
  const OrderAccountIdentity(this.storage);

  final FlutterSecureStorage storage;
  static const _secretKey = 'order_account_identity_secret_v1';
  static Future<void> _lock = Future<void>.value();

  Future<OrderAccountScope> resolve({
    required BrokerId broker,
    required String accountNo,
    required String environment,
    String productCode = '',
  }) async {
    if (accountNo.trim().isEmpty ||
        !const {'live', 'mock', 'paper'}.contains(environment)) {
      throw const StorageError('주문 기록의 계좌 또는 실행 환경을 확인할 수 없습니다.');
    }
    // Serialize the read/create across provider instances and account switches.
    final result = _lock.then((_) async {
      var encoded = await storage.read(key: _secretKey);
      if (encoded == null) {
        final random = Random.secure();
        encoded = base64Encode(List.generate(32, (_) => random.nextInt(256)));
        await storage.write(key: _secretKey, value: encoded);
      }
      final secret = base64Decode(encoded);
      if (secret.length != 32) {
        throw const StorageError('계좌 식별 키가 손상되었습니다. 자동 재생성하지 않습니다.');
      }
      final identity = jsonEncode([
        broker.storageKey,
        accountNo.trim(),
        productCode.trim(),
      ]);
      return OrderAccountScope(
        broker: broker,
        accountId: Hmac(
          sha256,
          secret,
        ).convert(utf8.encode(identity)).toString(),
        environment: environment,
      );
    });
    _lock = result.then((_) {}, onError: (Object _) {});
    return result;
  }
}
