import 'dart:convert';
import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../persistence/json_store.dart';

/// Persist a complete credential set before publishing its random reference.
/// The previous reference remains usable if secure storage or publication fails.
class BrokerCredentialProfile {
  BrokerCredentialProfile(this.storage, this.broker, this.legacyKeys);
  final FlutterSecureStorage storage;
  final String broker;
  final List<String> legacyKeys;
  static final _writes = <String, Future<void>>{};
  static final _reference = RegExp(r'^[0-9a-f]{32}$');

  Future<T> serialized<T>(Future<T> Function() action) {
    final pending = (_writes[broker] ?? Future<void>.value()).then(
      (_) => action(),
    );
    _writes[broker] = pending.then<void>((_) {}, onError: (_, _) {});
    return pending;
  }

  String _key(String id) => '${broker}_profile_v1_$id';

  Future<Map<String, dynamic>?> read(Map<String, dynamic> public) async {
    final id = public['profile_id'];
    if (id is! String || !_reference.hasMatch(id)) return null;
    final raw = await storage.read(key: _key(id));
    if (raw == null) return null;
    final profile = jsonDecode(raw) as Map<String, dynamic>;
    if (profile['environment'] != public['environment'] ||
        profile['account_product_code'] != public['account_product_code']) {
      return null;
    }
    return profile;
  }

  Future<void> publish(String path, Map<String, dynamic> profile) async {
    final old = await JsonStore.read(path);
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await storage.write(key: _key(id), value: jsonEncode(profile));
    await JsonStore.write(path, {
      'profile_id': id,
      'environment': profile['environment'],
      if (profile.containsKey('account_product_code'))
        'account_product_code': profile['account_product_code'],
    });
    final oldId = old?['profile_id'];
    // No fallback to legacy fields when a published profile is missing.
    for (final key in [
      ...legacyKeys,
      if (oldId is String && _reference.hasMatch(oldId)) _key(oldId),
    ]) {
      try {
        await storage.write(key: key, value: null);
      } on Exception {
        // Publication is complete. An orphaned secure key cannot select a profile.
      }
    }
  }
}
