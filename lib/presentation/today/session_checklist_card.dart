import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../../data/orders/session_checklist_store.dart';
import '../../domain/orders/session_timeline.dart';
import '../../providers/broker_provider.dart';
import '../../providers/session_provider.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import 'session_schedule_card.dart';

class SessionChecklistCard extends ConsumerWidget {
  const SessionChecklistCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(sessionIsTradingDayProvider)) return const SizedBox.shrink();
    final date = dateDash(ref.watch(sessionTradingDateProvider));
    final store = ref.watch(sessionChecklistStoreProvider);
    // A different account or trading day gets fresh local state, even when
    // Riverpod retains previous data while loading the new list.
    return _Checklist(key: ValueKey((store, date)), store: store, date: date);
  }
}

class _Checklist extends ConsumerStatefulWidget {
  const _Checklist({super.key, required this.store, required this.date});
  final SessionChecklistStore store;
  final String date;

  @override
  ConsumerState<_Checklist> createState() => _ChecklistState();
}

class _ChecklistState extends ConsumerState<_Checklist> {
  final _saving = <String>{};
  final _failed = <String, bool>{};
  bool _remainingOnly = false;
  String? _announcement;

  bool _current() {
    if (!mounted ||
        !identical(ref.read(sessionChecklistStoreProvider), widget.store)) {
      return false;
    }
    final now = toEt(ref.read(orderClockProvider)().toUtc());
    if (dateDash(now) != widget.date) {
      ref.invalidate(sessionNowEtProvider);
      return false;
    }
    return dateDash(ref.read(sessionTradingDateProvider)) == widget.date;
  }

  Future<void> _save(SessionChecklistItem item, bool done) async {
    if (_saving.contains(item.id) ||
        item.id == 'performance_snapshot' ||
        !_current()) {
      return;
    }
    setState(() {
      _saving.add(item.id);
      _failed.remove(item.id);
      _announcement = null;
    });
    try {
      await widget.store.setDone(widget.date, item.id, done);
      if (!_current()) return;
      ref.invalidate(sessionChecklistProvider);
      setState(() {
        _saving.remove(item.id);
        _announcement = '${item.title} · ${done ? '완료' : '미완료'}로 저장했습니다.';
      });
    } catch (_) {
      if (!_current()) return;
      setState(() {
        _saving.remove(item.id);
        _failed[item.id] = done;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(sessionChecklistProvider);
    return SectionCard(
      key: const ValueKey('today-session-checklist-card'),
      title: '오늘 체크리스트',
      child: value.isLoading
          ? const Text('점검 기록 확인 중…', style: DsTextStyles.body)
          : value.hasError || value.asData == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '점검 기록을 읽지 못했습니다. 계좌 연결과 저장 공간을 확인하세요. 손상된 기록은 복구 전까지 덮어쓰지 않습니다.',
                  style: DsTextStyles.body,
                ),
                TextButton(
                  onPressed: () {
                    if (ref.read(sessionIdentityProvider).hasError) {
                      ref.invalidate(sessionIdentityProvider);
                    }
                    ref.invalidate(sessionChecklistProvider);
                  },
                  child: const Text('점검 다시 읽기'),
                ),
              ],
            )
          : _list(value.requireValue),
    );
  }

  Widget _list(List<SessionChecklistItem> items) {
    final slot = ref.watch(sessionCurrentSlotProvider);
    final count = items.where((item) => item.done).length;
    final visible = items.where((item) => !_remainingOnly || !item.done);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${widget.date} ET · 직접 표시한 항목은 주문 승인과 무관합니다.',
          style: DsTextStyles.body,
        ),
        const SizedBox(height: 10),
        Text('$count / ${items.length} 완료', style: DsTextStyles.value),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: items.isEmpty ? 0 : count / items.length,
          color: AppColors.statusOk,
          backgroundColor: AppColors.border,
          semanticsLabel: '오늘의 점검 진행률',
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Text('${items.length - count}개 남음', style: DsTextStyles.body),
            FilterChip(
              label: const Text('남은 항목만'),
              selected: _remainingOnly,
              onSelected: (value) => setState(() => _remainingOnly = value),
            ),
          ],
        ),
        if (_announcement != null)
          Semantics(
            liveRegion: true,
            child: Text(_announcement!, style: DsTextStyles.body),
          ),
        for (final group in SessionSlot.values)
          if (visible.any((item) => item.slot == group)) ...[
            const Divider(),
            Text(group.label, style: DsTextStyles.sectionLabel),
            for (final item in visible.where((item) => item.slot == group))
              _row(item, slot == group),
          ],
      ],
    );
  }

  Widget _row(SessionChecklistItem item, bool active) {
    final saving = _saving.contains(item.id);
    final automatic = item.id == 'performance_snapshot';
    final retry = _failed[item.id];
    return Column(
      key: ValueKey('today-session-checklist-item-${item.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          value: item.done,
          onChanged: automatic || saving ? null : (v) => _save(item, v == true),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          activeColor: AppColors.statusOk,
          title: Text(
            item.title,
            style: DsTextStyles.body.copyWith(
              color: item.done
                  ? AppColors.textSecondary
                  : AppColors.textPrimary,
              decoration: item.done ? TextDecoration.lineThrough : null,
            ),
          ),
          subtitle: !active && !automatic && !saving
              ? null
              : Wrap(
                  spacing: 8,
                  children: [
                    if (active)
                      const Text('지금', style: DsTextStyles.sectionLabel),
                    if (automatic)
                      const Text('자동 저장 항목', style: DsTextStyles.body),
                    if (saving)
                      Semantics(
                        liveRegion: true,
                        child: const Text('저장 중…', style: DsTextStyles.body),
                      ),
                  ],
                ),
        ),
        if (retry != null)
          Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '저장하지 못했습니다. 저장 공간과 날짜를 확인하세요.',
                  style: DsTextStyles.body,
                ),
                TextButton(
                  onPressed: () => _save(item, retry),
                  child: const Text('저장 다시 시도'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
