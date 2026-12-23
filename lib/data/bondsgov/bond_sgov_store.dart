import '../../domain/bondsgov/bond_sgov_config.dart';
import '../../domain/bondsgov/bond_sgov_types.dart';
import '../persistence/json_store.dart';
import '../persistence/paths.dart';

/// bond_sgov(채권/현금 전환 루프, §9.2) 영속 저장소. `RegimeStore`의 경로별
/// 직렬화 큐 패턴을 재사용해 원장 append 동시성을 보장한다. 설정·배당 리마인더는
/// 계좌별 스코프([brokerScope])를 따르지만, 가격 캐시는 브로커 무관 전역이다.
class BondSgovStore {
  const BondSgovStore({this.brokerScope});

  final String? brokerScope;

  static final Map<String, Future<void>> _writeLocks = {};

  Future<T> _serialized<T>(String path, Future<T> Function() operation) {
    final previous = _writeLocks[path] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>((_) {}, onError: (_, _) {});
    _writeLocks[path] = tail;
    tail.whenComplete(() {
      if (identical(_writeLocks[path], tail)) _writeLocks.remove(path);
    });
    return result;
  }

  Future<BondSgovConfig> loadConfig() async {
    final path = await AppPaths.bondSgovConfigFile(brokerScope: brokerScope);
    final raw = await JsonStore.read(path);
    if (raw == null) return BondSgovConfig.defaultConfig;
    return BondSgovConfig.fromJson(raw);
  }

  Future<void> saveConfig(BondSgovConfig config) async {
    final path = await AppPaths.bondSgovConfigFile(brokerScope: brokerScope);
    await JsonStore.write(path, config.toJson());
  }

  Future<List<BondSgovLedgerEntry>> loadLedger() async {
    final path = await AppPaths.bondSgovLedgerFile(brokerScope: brokerScope);
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((m) => BondSgovLedgerEntry.fromJson(m.cast<String, dynamic>()))
        .toList(growable: false);
  }

  /// 원장에 한 건을 append한다(append-only). 같은 파일에 대한 동시 append가
  /// 서로를 덮어쓰지 않도록 read-modify-write 전체를 직렬화한다.
  Future<void> appendLedger(BondSgovLedgerEntry entry) async {
    final path = await AppPaths.bondSgovLedgerFile(brokerScope: brokerScope);
    return _serialized(path, () async {
      final existing = await loadLedger();
      final next = [...existing, entry];
      await JsonStore.write(path, next.map((e) => e.toJson()).toList());
    });
  }

  Future<BondSgovDividendReminderState> loadDividendReminderState() async {
    final path = await AppPaths.bondSgovDividendReminderFile(
      brokerScope: brokerScope,
    );
    final raw = await JsonStore.read(path);
    if (raw == null) return const BondSgovDividendReminderState();
    return BondSgovDividendReminderState.fromJson(raw);
  }

  Future<void> saveDividendReminderState(
    BondSgovDividendReminderState state,
  ) async {
    final path = await AppPaths.bondSgovDividendReminderFile(
      brokerScope: brokerScope,
    );
    await JsonStore.write(path, state.toJson());
  }

  /// SGOV 종가 캐시(날짜 오름차순, 중복은 마지막 값이 남는다). 브로커 무관
  /// 전역 파일이다.
  Future<List<(String, double)>> loadPriceCache() async {
    final path = await AppPaths.bondSgovPriceCacheFile();
    final raw = await JsonStore.readList(path);
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((m) {
          final date = m['date'] as String? ?? '';
          final close = (m['close'] as num?)?.toDouble() ?? 0.0;
          return (date, close);
        })
        .where((row) => row.$1.isNotEmpty && row.$2.isFinite && row.$2 > 0)
        .toList(growable: false);
  }

  Future<void> savePriceCache(List<(String, double)> rows) async {
    final path = await AppPaths.bondSgovPriceCacheFile();
    final byDate = <String, double>{};
    for (final row in rows) {
      byDate[row.$1] = row.$2;
    }
    final sorted = byDate.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    await JsonStore.write(
      path,
      sorted.map((e) => {'date': e.key, 'close': e.value}).toList(),
    );
  }
}
