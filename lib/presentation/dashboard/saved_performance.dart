import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/dongpa/ledger_review.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/session_timeline.dart';
import '../../domain/performance/daily_performance.dart';
import '../../providers/broker_provider.dart';
import '../../providers/session_provider.dart';
import '../theme/colors.dart';
import '../widgets/money_text.dart';
import '../widgets/review_controls.dart';
import '../widgets/review_source.dart';
import '../widgets/section_card.dart';

class SavedPerformance extends ConsumerWidget {
  const SavedPerformance({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(dailyPerformanceHistoryProvider);
    void reload() => ref.invalidate(dailyPerformanceHistoryProvider);
    if (data.isLoading) {
      return const SingleChildScrollView(
        child: ReviewNotice('저장 기록 확인 중', loading: true),
      );
    }
    if (data.hasError) {
      return SingleChildScrollView(
        child: ReviewNotice('저장 기록을 불러오지 못했습니다.', retry: reload),
      );
    }
    return _SavedList(
      key: ObjectKey(data.requireValue),
      source: data.requireValue,
      broker: ref.watch(selectedBrokerProvider).displayName,
      reload: reload,
    );
  }
}

enum _Phase {
  all('전체'),
  after('마감 후'),
  before('마감 전'),
  unknown('기준 미상');

  const _Phase(this.label);
  final String label;
  static _Phase of(DailyPerformance day) => switch (day.phase) {
    PerformancePhase.afterClose => after,
    PerformancePhase.beforeClose => before,
    null => unknown,
  };
}

class _SavedList extends StatefulWidget {
  const _SavedList({
    super.key,
    required this.source,
    required this.broker,
    required this.reload,
  });
  final List<DailyPerformance> source;
  final String broker;
  final VoidCallback reload;
  @override
  State<_SavedList> createState() => _SavedState();
}

class _SavedState extends State<_SavedList> {
  final query = TextEditingController();
  final comparison = GlobalKey();
  _Phase phase = _Phase.all;
  final selected = <DailyPerformance>[];
  final duplicates = <String>{};
  late final List<DailyPerformance> days;

  @override
  void initState() {
    super.initState();
    final seen = <String>{};
    for (final day in widget.source) {
      if (!seen.add(day.date)) duplicates.add(day.date);
    }
    days = [...widget.source]..sort((a, b) => b.date.compareTo(a.date));
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  String? reason(DailyPerformance day) {
    if (duplicates.contains(day.date)) return '날짜 중복';
    if (!day.hasValidFigures || day.drawdownRate > 0 || day.drawdownRate < -1) {
      return '수치 확인 필요';
    }
    if (day.phase == null || day.priceDate == null) return '가격 기준 미상';
    if (day.phase == PerformancePhase.beforeClose) return '마감 전 기록';
    final date = reviewDate(day.date);
    if (date == null ||
        day.date != day.priceDate ||
        sessionDay(date) != SessionDay.trading) {
      return '가격일 확인 필요';
    }
    return null;
  }

  void toggle(DailyPerformance day) {
    setState(() {
      if (!selected.remove(day) && selected.length < 2) selected.add(day);
      selected.sort((a, b) => a.date.compareTo(b.date));
    });
    if (selected.length == 2) {
      FocusScope.of(context).unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = comparison.currentContext;
        if (mounted && target != null) Scrollable.ensureVisible(target);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = days
        .where(
          (d) =>
              (phase == _Phase.all || phase == _Phase.of(d)) &&
              matchesReviewText(query.text, '${d.date} ${d.priceDate ?? ''}'),
        )
        .toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: '${widget.broker} · 저장한 계산 성과 · USD',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ReviewHint('기기에 저장한 증권사별 모의 기록입니다. 계좌·설정이 달라졌을 수 있습니다.'),
                TextButton.icon(
                  onPressed: widget.reload,
                  icon: const Icon(Icons.refresh),
                  label: const Text('저장 기록 다시 읽기'),
                ),
                if (days.isNotEmpty) ...[
                  const ReviewHint(
                    '기록일과 가격일이 일치하는 마감 후 기록 두 건을 선택하세요. 검색과 페이지를 바꿔도 선택을 유지합니다.',
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final day in selected)
                        InputChip(
                          label: Text(day.date),
                          deleteIcon: const Icon(Icons.cancel),
                          deleteButtonTooltipMessage: "${day.date} 선택 해제",
                          onDeleted: () => toggle(day),
                        ),
                    ],
                  ),
                  if (selected.length == 2)
                    _Delta(
                      key: comparison,
                      first: selected.first,
                      last: selected.last,
                    ),
                ],
              ],
            ),
          ),
          if (days.isEmpty)
            const ReviewNotice('저장된 일별 기록이 없습니다.')
          else
            SectionCard(
              title: '일별 기록 · ${visible.length} / ${days.length}건',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ReviewSearch(
                    label: '기록일·가격일 검색',
                    controller: query,
                    changed: () => setState(() {}),
                  ),
                  ReviewChoices(
                    labels: {for (final p in _Phase.values) p: p.label},
                    selected: phase,
                    onChanged: (p) => setState(() => phase = p),
                  ),
                  const SizedBox(height: 10),
                  ReviewPages<DailyPerformance>(
                    key: ValueKey((phase, query.text)),
                    items: visible,
                    label: '저장 기록',
                    empty: '조건에 맞는 저장 기록이 없습니다',
                    itemBuilder: (day) {
                      final blocked = reason(day);
                      final active = selected.contains(day);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${day.date} · ${_Phase.of(day).label}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          ReviewHint('가격일 ${day.priceDate ?? '미상'}'),
                          if (day.hasValidFigures) ...[
                            ReviewMetric('자산', formatUsd(day.totalAssets)),
                            ReviewMetric(
                              '현금 · 수량',
                              '${formatUsd(day.cashBalance)} · ${day.holdingQty}주',
                            ),
                            ReviewMetric(
                              '누적 실현',
                              formatUsd(day.realizedPnlToDate),
                            ),
                            ReviewMetric('평가손익', formatUsd(day.unrealizedPnl)),
                            if (day.drawdownRate >= -1 && day.drawdownRate <= 0)
                              ReviewMetric(
                                '낙폭',
                                '${(day.drawdownRate * 100).toStringAsFixed(2)}%',
                              ),
                          ],
                          if (blocked != null)
                            ReviewHint('비교 제외 · $blocked', warning: true)
                          else
                            OutlinedButton(
                              key: ValueKey('compare-${day.date}'),
                              onPressed: active || selected.length < 2
                                  ? () => toggle(day)
                                  : null,
                              child: Text(
                                active
                                    ? '선택 해제'
                                    : selected.length == 2
                                    ? '두 건 선택됨'
                                    : '비교 선택',
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Delta extends StatelessWidget {
  const _Delta({super.key, required this.first, required this.last});
  final DailyPerformance first, last;

  @override
  Widget build(BuildContext context) {
    final qty = last.holdingQty - first.holdingQty;
    final pp = (last.drawdownRate - first.drawdownRate) * 100;
    String delta(double value) =>
        value.isFinite ? formatSignedUsd(value) : '미확인';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(color: AppColors.border),
        Semantics(
          liveRegion: true,
          child: Text(
            '${first.date} → ${last.date}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        ReviewMetric('자산 차이', delta(last.totalAssets - first.totalAssets)),
        ReviewMetric('현금 차이', delta(last.cashBalance - first.cashBalance)),
        ReviewMetric('수량 차이', '${qty > 0 ? '+' : ''}$qty주'),
        ReviewMetric(
          '누적 실현 차이',
          delta(last.realizedPnlToDate - first.realizedPnlToDate),
        ),
        ReviewMetric(
          '평가손익 차이',
          delta(last.unrealizedPnl - first.unrealizedPnl),
        ),
        ReviewMetric('낙폭 차이', '${pp > 0 ? '+' : ''}${pp.toStringAsFixed(2)}%p'),
        const ReviewHint('두 저장값의 단순 차이입니다. 입출금이 포함될 수 있습니다.'),
      ],
    );
  }
}
