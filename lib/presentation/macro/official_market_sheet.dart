import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../../data/market/official_market_data.dart';
import '../../providers/macro_provider.dart';

class OfficialMarketButton extends StatelessWidget {
  const OfficialMarketButton({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.source_outlined),
    label: const Text('공식 시장 자료'),
    onPressed: () => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '공식 시장 자료',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const Text('배분을 검토할 때 참고하는 일별 공표값입니다.'),
              for (final feed in OfficialMarketFeed.values) _FeedRow(feed),
            ],
          ),
        ),
      ),
    ),
  );
}

class _FeedRow extends ConsumerWidget {
  const _FeedRow(this.feed);
  final OfficialMarketFeed feed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = officialMarketObservationProvider(feed);
    final result = ref.watch(provider);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${feed.publisher} · ${feed.label}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(feed.description),
          result.when(
            skipLoadingOnRefresh: false,
            loading: () => const Text('공표값 조회 중…'),
            error: (_, _) => const Text('조회 실패 · 다시 조회해 주세요.'),
            data: (data) {
              final obs = data.observation;
              final now = nowEt();
              final age = obs == null
                  ? 0
                  : DateTime.utc(
                      now.year,
                      now.month,
                      now.day,
                    ).difference(obs.day).inDays;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (data.notice != null) Text(data.notice!),
                  if (obs == null)
                    const Text('확인된 값 없음')
                  else ...[
                    Text(
                      '${data.cached ? "마지막 저장값" : "공표값"} ${obs.value.toStringAsFixed(2)}${feed == OfficialMarketFeed.sofr ? "%" : "포인트"}',
                    ),
                    Text(
                      '미국 기준일 ${dateDash(obs.day)}${age > 0 ? " · $age일 전" : ""}',
                    ),
                    Text(
                      '수집 ${localMinuteStamp(obs.fetchedAt)} · 기기 시각',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              );
            },
          ),
          TextButton(
            onPressed: result.isLoading ? null : () => ref.invalidate(provider),
            child: Text('${feed.label} 다시 조회'),
          ),
        ],
      ),
    );
  }
}
