import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/breakout/breakout_simulator.dart';
import '../data/repositories/breakout_config_repository.dart';
import '../domain/breakout/breakout_config.dart';
import '../domain/breakout/breakout_types.dart';
import '../domain/broker/broker_types.dart';
import 'broker_provider.dart';
import 'dongpa_provider.dart';

/// 돌파매매(작은 루프 #2) provider 배선. 동파의 config/state provider 구조를
/// 대칭으로 복제한다 — 가격 데이터는 [dongpaPriceDataProvider]의 SOXL 종가
/// 시계열을 그대로 재사용하고(중복 페치 없음), 리플레이는 동파와 마찬가지로
/// Isolate에 오프로드한다. 기존 동파 파이프라인은 한 줄도 건드리지 않는다.
final breakoutConfigRepositoryProvider = Provider<BreakoutConfigRepository>((
  ref,
) {
  final brokerScope = ref.watch(selectedBrokerProvider).storageKey;
  return BreakoutConfigRepository(brokerScope: brokerScope);
});

final breakoutConfigProvider = FutureProvider<BreakoutConfig>((ref) async {
  final repo = ref.watch(breakoutConfigRepositoryProvider);
  return await repo.load() ?? BreakoutConfig.defaultConfig;
});

/// 동파 가격 데이터의 SOXL 종가 시계열을 (DateTime, double) 리스트로 변환.
/// 파싱 불가한 행은 건너뛴다(동파 파이프라인과 동일 데이터라 정상 데이터엔
/// 결측이 없다).
List<(DateTime, double)> _breakoutPrices(List<(String, double)> raw) {
  final out = <(DateTime, double)>[];
  for (final row in raw) {
    final date = _parseDate(row.$1);
    if (date == null) continue;
    out.add((date, row.$2));
  }
  return out;
}

DateTime? _parseDate(String value) {
  final datePart = value.length >= 10 ? value.substring(0, 10) : value;
  final parts = datePart.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

final breakoutStateProvider = FutureProvider.autoDispose<BreakoutState>((
  ref,
) async {
  final config = await ref.watch(breakoutConfigProvider.future);
  final priceData = await ref.watch(dongpaPriceDataProvider.future);
  final prices = _breakoutPrices(priceData.prices);

  final now = ref.watch(dongpaNowProvider);
  final today = DateTime(now.year, now.month, now.day);

  // simulateBreakout은 전체 히스토리를 매 호출 리플레이하므로 동파와 동일하게
  // Isolate로 오프로드해 UI 스레드 잰크를 피한다.
  return Isolate.run(
    () => _buildBreakoutStateIsolate(
      _BuildBreakoutStateArgs(config: config, prices: prices, today: today),
    ),
  );
});

class _BuildBreakoutStateArgs {
  const _BuildBreakoutStateArgs({
    required this.config,
    required this.prices,
    required this.today,
  });

  final BreakoutConfig config;
  final List<(DateTime, double)> prices;
  final DateTime today;
}

BreakoutState _buildBreakoutStateIsolate(_BuildBreakoutStateArgs args) {
  return buildBreakoutState(args.config, args.prices, args.today);
}
