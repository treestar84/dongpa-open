import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/date_format.dart';
import '../../core/time.dart';
import '../../domain/nyse/nyse_calendar_store.dart';
import '../../domain/orders/session_timeline.dart';
import '../../providers/broker_provider.dart';
import '../../providers/session_provider.dart';
import '../../providers/today_approval_provider.dart';
import '../design_system/ds_motion.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';

/// Lives above the scrollable, so scrolling past the header cannot stop the
/// day key from changing. Other tabs and a backgrounded app need no timers.
class SessionClockHost extends ConsumerStatefulWidget {
  const SessionClockHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SessionClockHost> createState() => _SessionClockHostState();
}

class _SessionClockHostState extends ConsumerState<SessionClockHost>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _visible = false;
  DateTime? _lastTick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (_visible == enabled) return;
    _visible = enabled;
    _timer?.cancel();
    if (enabled) WidgetsBinding.instance.addPostFrameCallback((_) => _tick());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _timer?.cancel();
    if (state == AppLifecycleState.resumed) _tick();
  }

  void _tick() {
    _timer?.cancel();
    if (!mounted || !_visible) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    ref.invalidate(sessionNowEtProvider);
    final now = toEt(ref.read(orderClockProvider)().toUtc());
    // The live gate includes exactly hh:mm:00.000000. Refresh again immediately
    // after that instant without spinning when a test or device clock stalls.
    final onDeadline =
        sessionDay(now) == SessionDay.trading &&
        now.hour * 60 + now.minute == todayCloseCutoff(now) &&
        now.second == 0 &&
        now.millisecond == 0 &&
        now.microsecond == 0 &&
        _lastTick != now;
    _lastTick = now;
    final delay = onDeadline
        ? const Duration(milliseconds: 1)
        : Duration(
            microseconds:
                Duration.microsecondsPerMinute -
                now.microsecondsSinceEpoch % Duration.microsecondsPerMinute,
          );
    _timer = Timer(delay, _tick);
  }

  @override
  Widget build(BuildContext context) => widget.child;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }
}

extension SessionSlotLabel on SessionSlot {
  String get label => switch (this) {
    SessionSlot.preMarket => '개장 전 준비',
    SessionSlot.postOpenCheck => '개장 후 확인',
    SessionSlot.locDeadline => '종가 점검',
    SessionSlot.postClose => '마감 후 대조',
  };
}

String sessionTimeLabel(DateTime et) {
  final seoul = tz.TZDateTime.from(et, tz.getLocation('Asia/Seoul'));
  return '${et.month}/${et.day} ${hourMinute(et)} ET · 한국 ${seoul.month}/${seoul.day} ${hourMinute(seoul)}';
}

class SessionScheduleCard extends ConsumerStatefulWidget {
  const SessionScheduleCard({super.key});

  @override
  ConsumerState<SessionScheduleCard> createState() =>
      _SessionScheduleCardState();
}

class _SessionScheduleCardState extends ConsumerState<SessionScheduleCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(sessionNowEtProvider);
    final schedule = SessionSchedule(now);
    final today = schedule.kind == SessionDay.trading;
    final cutoff = today ? todayCloseCutoff(now) : null;
    final deadline = cutoff == null ? null : sessionInstant(now, cutoff);
    final expired =
        deadline != null && now.isAfter(deadline) && !todayCloseOrderOpen(now);
    final active = schedule.active;
    final next = schedule.nextCheck;
    final notice =
        expired &&
        now.hour * 60 + now.minute < NyseCalendarStore.closeMinute(now);
    final title = switch (schedule.kind) {
      SessionDay.uncovered => '미국 거래일 달력 범위 밖',
      SessionDay.closed => '미국 휴장일',
      SessionDay.trading when notice => 'KIS SOXL 접수 마감됨',
      SessionDay.trading when active != null => '지금 · ${active.label}',
      SessionDay.trading when next != null => '다음 · ${next.slot.label}',
      _ => '오늘의 점검 시간 종료',
    };
    final summary = switch (schedule.kind) {
      SessionDay.uncovered => '내장 달력을 갱신해야 일정을 확인할 수 있습니다.',
      SessionDay.closed =>
        schedule.nextOpen == null
            ? '다음 개장일 확인 보류'
            : '다음 개장 · ${sessionTimeLabel(schedule.nextOpen!)}',
      _ when notice => sessionTimeLabel(deadline),
      _ when active != null => sessionTimeLabel(now),
      _ when next != null => sessionTimeLabel(next.at),
      _ => '다음 거래일 확인 보류',
    };
    return SectionCard(
      key: const ValueKey('today-session-schedule'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: _expanded,
            child: InkWell(
              key: const ValueKey('session-schedule-toggle'),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 16,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: DsTextStyles.value.copyWith(
                              color: notice ? AppColors.warning : null,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(summary, style: DsTextStyles.body),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      _expanded ? Icons.expand_less : Icons.expand_more,
                      semanticLabel: '거래 일정',
                    ),
                  ],
                ),
              ),
            ),
          ),
          DsReveal(
            visible: _expanded,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(),
                  Text(
                    '미국 ${dateDash(now)} 기준',
                    style: DsTextStyles.sectionLabel,
                  ),
                  if (today) ...[
                    if (next != null)
                      _moment('다음 점검 · ${next.slot.label}', next.at),
                    _moment('정규장 시작', sessionInstant(now, 570)),
                    if (deadline != null)
                      _moment(
                        expired ? 'KIS SOXL 접수 마감됨' : 'KIS SOXL 접수 마감 시각',
                        deadline,
                        highlight: true,
                      ),
                    _moment(
                      NyseCalendarStore.earlyCloses.contains(
                            DateTime(now.year, now.month, now.day),
                          )
                          ? '정규장 조기 폐장'
                          : '정규장 마감',
                      sessionInstant(now, NyseCalendarStore.closeMinute(now)),
                    ),
                    for (final window in schedule.windows)
                      _window(window, now, active == window.slot),
                  ] else if (next != null)
                    _moment('다음 점검 · ${next.slot.label}', next.at),
                  if (schedule.nextOpen != null)
                    _moment('다음 거래일 개장', schedule.nextOpen!)
                  else
                    const Text(
                      '다음 거래일은 달력 범위 밖이라 확인을 보류합니다.',
                      style: DsTextStyles.body,
                    ),
                  const SizedBox(height: 10),
                  const Text(
                    '점검용 일정입니다. 개별 주문의 접수 기준은 확인창에서 다시 확인하세요.',
                    style: DsTextStyles.body,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _moment(String title, DateTime time, {bool highlight = false}) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: DsTextStyles.sectionLabel.copyWith(
                color: highlight ? AppColors.warning : AppColors.textPrimary,
              ),
            ),
            Text(sessionTimeLabel(time), style: DsTextStyles.body),
          ],
        ),
      );

  Widget _window(SessionWindow window, DateTime day, bool active) {
    final from = sessionInstant(day, window.start);
    final to = sessionInstant(day, window.end);
    final seoul = tz.getLocation('Asia/Seoul');
    final start = tz.TZDateTime.from(from, seoul);
    final end = tz.TZDateTime.from(to, seoul);
    final rollover = start.day != end.day ? '${end.month}/${end.day} ' : '';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${window.slot.label}${active ? ' · 현재 구간' : ''}',
            style: DsTextStyles.sectionLabel.copyWith(
              color: active ? AppColors.accent : AppColors.textPrimary,
            ),
          ),
          Text(
            '${hourMinute(from)}–${hourMinute(to)} ET · 한국 ${start.month}/${start.day} ${hourMinute(start)}–$rollover${hourMinute(end)}',
            style: DsTextStyles.body,
          ),
        ],
      ),
    );
  }
}
