import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trade_bot/data/orders/order_account_identity.dart';
import 'package:trade_bot/domain/broker/broker_types.dart';

class _Storage extends Mock implements FlutterSecureStorage {}

void main() {
  late _Storage storage;
  late Map<String, String> secureValues;
  setUp(() {
    storage = _Storage();
    secureValues = {};
    when(
      () => storage.read(key: any(named: 'key')),
    ).thenAnswer((call) async => secureValues[call.namedArguments[#key]]);
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((call) async {
      secureValues[call.namedArguments[#key] as String] =
          call.namedArguments[#value] as String;
    });
  });

  test(
    'concurrent first use and fresh identity instance yield stable opaque IDs',
    () async {
      final identities = await Future.wait(
        List.generate(
          8,
          (_) => OrderAccountIdentity(storage).resolve(
            broker: BrokerId.kis,
            accountNo: '12345678',
            productCode: '01',
            environment: 'live',
          ),
        ),
      );
      expect(identities.map((value) => value.key).toSet(), hasLength(1));
      expect(identities.first.accountId, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(identities.first.key, isNot(contains('12345678')));
      expect(secureValues, hasLength(1));
      expect(secureValues.values.single, isNot(contains('12345678')));
    },
  );

  test('account/product/broker/environment each separate the scope', () async {
    final identity = OrderAccountIdentity(storage);
    final scopes = [
      await identity.resolve(
        broker: BrokerId.kis,
        accountNo: '12345678',
        productCode: '01',
        environment: 'live',
      ),
      await identity.resolve(
        broker: BrokerId.kis,
        accountNo: '87654321',
        productCode: '01',
        environment: 'live',
      ),
      await identity.resolve(
        broker: BrokerId.kis,
        accountNo: '12345678',
        productCode: '02',
        environment: 'live',
      ),
      await identity.resolve(
        broker: BrokerId.kis,
        accountNo: '12345678',
        productCode: '01',
        environment: 'mock',
      ),
      await identity.resolve(
        broker: BrokerId.kiwoom,
        accountNo: '12345678',
        productCode: '01',
        environment: 'live',
      ),
    ];
    expect(scopes.map((scope) => scope.key).toSet(), hasLength(5));
  });

  test(
    'secure storage failure never falls back to a shared account key',
    () async {
      when(
        () => storage.read(key: any(named: 'key')),
      ).thenThrow(StateError('locked'));
      await expectLater(
        OrderAccountIdentity(storage).resolve(
          broker: BrokerId.kis,
          accountNo: '12345678',
          environment: 'live',
        ),
        throwsStateError,
      );
    },
  );
}
