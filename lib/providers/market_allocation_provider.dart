import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/date_format.dart';
import '../core/error.dart';
import '../core/time.dart';
import '../data/market/market_model_client.dart';
import '../data/market/official_market_data.dart';
import '../domain/bigloop/market_assessment.dart';
import '../domain/bigloop/market_evidence.dart';
import '../domain/orders/order_account_scope.dart';
import 'bondsgov_provider.dart' show backtestPriceServiceProvider;
import 'broker_provider.dart';
import 'dongpa_provider.dart' show dongpaConfigProvider;
import 'dongpa_tqqq_provider.dart' show dongpaTqqqConfigProvider;
import 'breakout_provider.dart' show breakoutConfigProvider;
import 'kis_provider.dart';
import 'macro_provider.dart';

final marketPolicyProvider = FutureProvider<MarketPolicy>((ref) async {
  final raw = await rootBundle.loadString(
    'assets/policy/macro-allocation.json',
    cache: false,
  );
  return MarketPolicy.fromJson(jsonDecode(raw) as Map<String, dynamic>);
});
final marketModelSettingsProvider = Provider(
  (ref) => MarketModelSettings(ref.watch(secureStorageProvider)),
);
final marketModelConnectionProvider = FutureProvider<MarketModelConnection?>(
  (ref) => ref.watch(marketModelSettingsProvider).load(),
);
final marketModelClientProvider = Provider((ref) {
  final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 12)));
  ref.onDispose(() => dio.close(force: true));
  return MarketModelClient(dio);
});

MarketFact officialMarketFact(
  OfficialMarketFeed feed,
  OfficialFeedResult result,
  MarketPolicy policy,
  DateTime now,
) {
  final obs = result.observation;
  final et = toEt(now);
  final today = DateTime.utc(et.year, et.month, et.day);
  if (result.cached ||
      obs == null ||
      obs.fetchedAt.isAfter(now) ||
      now.difference(obs.fetchedAt) > policy.validity ||
      today.difference(obs.day).inDays > policy.maxAgeDays ||
      obs.day.isAfter(completedMarketSession(now)) ||
      (feed == OfficialMarketFeed.vix &&
          obs.day != completedMarketSession(now)) ||
      (feed == OfficialMarketFeed.sofr && !obs.day.isBefore(today))) {
    throw BusinessError('${feed.publisher} ${feed.label}의 최신 공표값을 확인할 수 없습니다.');
  }
  return MarketFact(
    feed.name,
    '${feed.publisher} · ${feed.label}',
    dateDash(obs.day),
    {feed.measure: obs.value},
    obs.digest,
    MarketFactKind.macro,
  );
}

typedef _Rates = ({double commission, double sellLevy});

final _feeSchedules = <String, Future<_Rates> Function(Ref)>{
  'dongpa': (ref) async {
    final c = await ref.watch(dongpaConfigProvider.future);
    return (commission: c.commissionRate, sellLevy: c.secFeeRate);
  },
  'dongpa-tqqq': (ref) async {
    final c = await ref.watch(dongpaTqqqConfigProvider.future);
    return (commission: c.commissionRate, sellLevy: c.secFeeRate);
  },
  'breakout': (ref) async {
    final c = await ref.watch(breakoutConfigProvider.future);
    return (commission: c.commissionRate, sellLevy: c.secFeeRate);
  },
};

/// Only public observations and dimensionless fee assumptions leave the device.
final marketEvidenceProvider = FutureProvider.autoDispose<MarketEvidence>((
  ref,
) async {
  final clock = ref.watch(orderClockProvider);
  final policyFuture = ref.watch(marketPolicyProvider.future);
  final quotes = ref.watch(backtestPriceServiceProvider);
  final official = ref.watch(officialMarketRepositoryProvider);
  final policy = await policyFuture;
  final started = clock();
  final session = completedMarketSession(started);
  final facts = await Future.wait(
    OfficialMarketFeed.values.map(
      (feed) async => officialMarketFact(
        feed,
        await official.refresh(feed),
        policy,
        clock(),
      ),
    ),
  );
  final schedules = policy.sleeves
      .map((s) => s.feeSchedule)
      .whereType<String>()
      .toSet();
  for (final schedule in schedules) {
    final read = _feeSchedules[schedule];
    if (read == null) throw BusinessError('비용 자료 연결이 필요합니다 · $schedule');
    final rates = await read(ref);
    facts.add(
      modeledFees(
        schedule,
        dateDash(toEt(started)),
        rates.commission,
        rates.sellLevy,
      ),
    );
  }
  final windows = <String, PriceWindow>{};
  for (final symbol in policy.symbols) {
    try {
      final bars = await quotes.fetchDailyCloses(
        symbol: symbol,
        start: session.subtract(Duration(days: policy.lookback * 2 + 14)),
        end: session.add(const Duration(days: 1)),
        requireVerifiedUsSeries: true,
      );
      final window = closeWindow(
        symbol: symbol,
        bars: bars,
        session: session,
        lookback: policy.lookback,
      );
      windows[symbol] = window;
      facts.add(window.fact);
    } on FormatException catch (e) {
      throw BusinessError(e.message);
    } catch (_) {
      throw BusinessError('$symbol 일봉을 검증할 수 없습니다. 잠시 후 자료를 다시 받으세요.');
    }
  }
  final heldSymbols = policy.sleeves.map((s) => s.symbol).toSet().toList()
    ..sort();
  for (var i = 0; i < heldSymbols.length; i++) {
    for (final other in heldSymbols.skip(i + 1)) {
      final pair = returnCorrelation(windows[heldSymbols[i]]!, windows[other]!);
      if (pair != null) facts.add(pair);
    }
  }
  final pack = MarketEvidence(policy, started, facts);
  if (!pack.validAt(clock())) {
    throw const BusinessError('자료를 받는 동안 거래 세션이 바뀌었습니다. 다시 받으세요.');
  }
  return pack;
});

/// The scope stays on the device. A switch away and back also revokes the
/// pending review, even if both accounts have identical capital or settings.
class ScopedMarketReview {
  const ScopedMarketReview(
    this.assessment,
    this.scopeKey,
    this.scopeGeneration,
  );
  final MarketAssessment assessment;
  final String scopeKey;
  final Future<OrderAccountScope?> scopeGeneration;
}

final stagedMarketReviewProvider = StateProvider<ScopedMarketReview?>(
  (ref) => null,
);

final marketEvidenceFreshProvider = Provider.autoDispose
    .family<bool, MarketEvidence>((ref, pack) {
      final now = ref.watch(orderClockProvider)();
      if (!pack.validAt(now)) return false;
      final timer = Timer(pack.expiresAt.difference(now), ref.invalidateSelf);
      ref.onDispose(timer.cancel);
      return true;
    });

final validatedMarketReviewProvider =
    FutureProvider.autoDispose<MarketAssessment?>((ref) async {
      final staged = ref.watch(stagedMarketReviewProvider);
      if (staged == null) return null;
      final clock = ref.watch(orderClockProvider);
      final scope = ref.watch(orderAccountScopeProvider.future);
      final config = ref.watch(marketModelConnectionProvider.future);
      final market = ref.watch(marketEvidenceProvider.future);
      final assessment = staged.assessment;
      final fresh = ref.watch(marketEvidenceFreshProvider(assessment.evidence));
      final current = await market;
      if (!fresh ||
          !identical(scope, staged.scopeGeneration) ||
          (await scope)?.key != staged.scopeKey ||
          (await config)?.identity != assessment.connection ||
          assessment.abstained ||
          current.hash != assessment.evidence.hash ||
          !current.validAt(clock()) ||
          !assessment.evidence.validAt(clock())) {
        throw const BusinessError(
          '계좌·시장 근거·모델이 바뀌었거나 제안이 만료되었습니다. 다시 분석하거나 기본 제안으로 돌아가세요.',
        );
      }
      return assessment;
    });
