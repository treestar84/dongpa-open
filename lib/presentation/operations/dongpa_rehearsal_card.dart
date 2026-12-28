import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../domain/dongpa/dongpa_rehearsal.dart';
import '../../domain/dongpa/rehearsal_report.dart';
import '../../providers/dongpa_rehearsal_provider.dart';
import '../design_system/ds_motion.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';

extension RehearsalLesson on RehearsalScenario {
  String get title => switch (this) {
    RehearsalScenario.normal => '정상 연속 운용',
    RehearsalScenario.partialFill => '부분 체결 중단',
    RehearsalScenario.missingCosts => '비용 누락 중단',
    RehearsalScenario.balanceMismatch => '잔액 불일치 중단',
    RehearsalScenario.unknownReceipt => '접수 불명 중단',
  };

  String get lesson => switch (this) {
    RehearsalScenario.normal => '계획과 가상 접수, 마감 후 정산을 한 단계씩 확인합니다.',
    RehearsalScenario.partialFill => '일부만 체결된 경우 주문 수량과 체결 수량, 남은 수량을 대조하세요.',
    RehearsalScenario.missingCosts => '누락된 비용을 0으로 처리하지 마세요. 체결별 비용 자료를 확인하세요.',
    RehearsalScenario.balanceMismatch => '정산한 현금과 가상 잔고를 대조하고 차이가 난 날짜를 확인하세요.',
    RehearsalScenario.unknownReceipt =>
      '주문을 다시 보내지 마세요. 원장의 주문번호와 증권사의 미체결·체결 내역을 대조하세요.',
  };
}

class DongpaRehearsalCard extends ConsumerStatefulWidget {
  const DongpaRehearsalCard({super.key});

  @override
  ConsumerState<DongpaRehearsalCard> createState() =>
      _DongpaRehearsalCardState();
}

class _DongpaRehearsalCardState extends ConsumerState<DongpaRehearsalCard>
    with WidgetsBindingObserver {
  late final DongpaRehearsalController controller;
  final _owner = Object();
  RehearsalScenario scenario = RehearsalScenario.normal;
  bool sellPriority = false;

  @override
  void initState() {
    super.initState();
    controller = ref.read(dongpaRehearsalControllerProvider.notifier);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) {
      unawaited(controller.pauseFrom(_owner));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      unawaited(controller.pauseFrom(_owner));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(controller.pauseFrom(_owner));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(dongpaRehearsalControllerProvider);
    return SectionCard(
      title: '오프라인 일일 자동 운용 검증',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '합성 시세 15거래일을 가상 시계로 진행합니다. 이 기기에서만 실행하며 실제 주문이나 계좌 조회는 없습니다.',
            style: DsTextStyles.body,
          ),
          const SizedBox(height: 12),
          value.when(
            loading: () => const Text('검증 원장 읽는 중…'),
            error: (_, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('검증 원장을 읽거나 저장하지 못했습니다.'),
                TextButton(
                  onPressed: controller.initialize,
                  child: const Text('다시 읽기'),
                ),
              ],
            ),
            data: (view) {
              final session = view.session;
              final running = session?.status == 'running';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (session != null) ...[
                    _current(view),
                    const Divider(height: 28),
                  ],
                  Text('새 연습 조건', style: DsTextStyles.pageTitle),
                  DropdownButton<RehearsalScenario>(
                    key: const ValueKey('rehearsal-scenario'),
                    isExpanded: true,
                    itemHeight: null,
                    value: scenario,
                    onChanged: running
                        ? null
                        : (v) {
                            if (v != null) setState(() => scenario = v);
                          },
                    items: [
                      for (final s in RehearsalScenario.values)
                        DropdownMenuItem(value: s, child: Text(s.title)),
                    ],
                  ),
                  Text(scenario.lesson, style: DsTextStyles.body),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: sellPriority,
                    onChanged: running
                        ? null
                        : (v) => setState(() => sellPriority = v ?? false),
                    title: const Text('매도 우선 · 같은 날 매수 억제 제약도 검증'),
                  ),
                  const Text(
                    '고정 가상 원금 \$13,000 · 매수 건당/일일 원금 한도 \$3,000 · 일일 6건. 수수료 0.07%, SEC 0은 연습용 가정입니다.',
                    style: DsTextStyles.body,
                  ),
                  if (session != null)
                    const Text(
                      '새로 만들면 표시 중인 연습이 새 세션으로 바뀝니다.',
                      style: DsTextStyles.body,
                    ),
                  OutlinedButton(
                    key: const ValueKey('create-offline-rehearsal'),
                    onPressed: running
                        ? null
                        : () => controller.create(
                            scenario,
                            sellPriority: sellPriority,
                          ),
                    child: const Text('새 검증 세션 만들기'),
                  ),
                  const Text(
                    '화면을 떠나거나 앱을 다시 열면 정지합니다. 확인이 필요한 연습은 자동으로 재개하지 않습니다.',
                    style: DsTextStyles.body,
                  ),
                  if (view.report case final report?
                      when report.days.isNotEmpty) ...[
                    const Divider(height: 28),
                    Text(
                      '날짜별 근거 · ${report.days.length}일',
                      style: DsTextStyles.pageTitle,
                    ),
                    for (
                      var index = report.days.length - 1;
                      index >= 0;
                      index--
                    )
                      _DayDetails(
                        key: ValueKey((session!.id, index)),
                        row: report.days[index],
                      ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _current(DongpaRehearsalView view) {
    final session = view.session!;
    final report = view.report!;
    final def = session.definition;
    final status = session.status;
    final running = status == 'running';
    final resumable = status == 'paused' && report.next != null;
    final ledger = session.ledger.state;
    final stateLabel = switch (status) {
      'running' => '가상 시계 자동 진행 중',
      'completed' => '${def.days.length}거래일 검증 완료',
      'review' => '사람 확인 대기',
      _ => '정지',
    };
    final next = report.next;
    final fees = view.totalFees;
    final message = session.message;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('저장된 연습', style: DsTextStyles.sectionLabel),
        Text(
          def.scenario.title,
          key: const ValueKey('current-rehearsal-scenario'),
          style: DsTextStyles.pageTitle,
        ),
        Text(
          def.sellPriority ? '매도 우선 적용' : '매도 우선 미적용',
          style: DsTextStyles.body,
        ),
        const SizedBox(height: 8),
        Text(
          '상태 · $stateLabel · ${session.cursor}/${def.days.length}거래일',
          style: DsTextStyles.value,
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: session.cursor / def.days.length,
          semanticsLabel: '정산 진행률',
        ),
        const SizedBox(height: 8),
        Text(
          '가상 현금 \$${ledger.cash.toStringAsFixed(2)} · 보유 ${ledger.holdingQty}주',
          style: DsTextStyles.body,
        ),
        Text(
          fees == null ? '정산 누계 비용 확인 불가' : '정산 완료 가정 비용 \$$fees',
          style: DsTextStyles.body,
        ),
        if (message != null &&
            RegExp(r'^[가-힣 ·,.!?…]{1,140}$').hasMatch(message))
          Text(message, style: DsTextStyles.body),
        if (report.damaged) ...[
          const Text(
            '연습 기록 일부를 확인할 수 없습니다. 다시 읽거나 새 세션을 만드세요.',
            style: TextStyle(color: AppColors.warning),
          ),
          TextButton(
            onPressed: controller.initialize,
            child: const Text('연습 다시 읽기'),
          ),
        ] else if (status == 'review') ...[
          const SizedBox(height: 8),
          const Text('중단 시 확인할 일', style: DsTextStyles.sectionLabel),
          Text(
            def.scenario.lesson,
            style: const TextStyle(color: AppColors.warning),
          ),
        ] else if (next != null) ...[
          const SizedBox(height: 8),
          Text(
            '다음 가상 단계 · ${displayTradingDate(next.day.date)} ${_time(next.minute)} ET',
            style: DsTextStyles.sectionLabel,
          ),
          Text(
            next.closing ? '가상 접수 대조와 마감 후 정산' : '계획 저장과 가상 접수',
            style: DsTextStyles.body,
          ),
        ] else
          const Text(
            '날짜별 근거에서 계획과 가상 체결, 비용을 비교하세요.',
            style: DsTextStyles.body,
          ),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              key: const ValueKey('start-offline-rehearsal'),
              onPressed: resumable ? () => controller.startFrom(_owner) : null,
              child: const Text('가상 시계 자동 진행'),
            ),
            OutlinedButton(
              onPressed: resumable
                  ? () => controller.startFrom(_owner, continuous: false)
                  : null,
              child: const Text('한 단계 실행'),
            ),
            TextButton(
              onPressed: running ? controller.pause : null,
              child: const Text('중지'),
            ),
          ],
        ),
      ],
    );
  }
}

String _time(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

class _DayDetails extends StatefulWidget {
  const _DayDetails({super.key, required this.row});
  final RehearsalDayReport row;
  @override
  State<_DayDetails> createState() => _DayDetailsState();
}

class _DayDetailsState extends State<_DayDetails> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final amounts = row.amounts;
    final label = switch (row.phase) {
      RehearsalPhase.completed => '정산 완료',
      RehearsalPhase.accepted => row.lines.isEmpty ? '계획만 확인' : '가상 접수',
      RehearsalPhase.planned => '계획 저장',
      RehearsalPhase.damaged => '표시 자료 손상',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: _expanded,
          child: TextButton(
            key: ValueKey('rehearsal-day-${row.date}'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              alignment: Alignment.centerLeft,
            ),
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Row(
              children: [
                Expanded(
                  child: Text('${displayTradingDate(row.date)} · $label'),
                ),
                Icon(_expanded ? Icons.expand_less : Icons.expand_more),
              ],
            ),
          ),
        ),
        DsReveal(
          visible: _expanded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (row.phase == RehearsalPhase.damaged)
                const Text('이 날짜의 근거를 확인할 수 없습니다.', style: DsTextStyles.body)
              else ...[
                Text(
                  '계획 ${row.lines.length}건${row.buySuppressed ? ' · 매수 억제' : ''}',
                  style: DsTextStyles.sectionLabel,
                ),
                for (final line in row.lines) ...[
                  Text(
                    '${line.side == 'buy' ? '매수' : '매도'} ${line.method} · ${line.qty}주${line.method == 'LOC' ? ' · USD ${line.price.toStringAsFixed(2)}' : ''}',
                    style: DsTextStyles.body,
                  ),
                  Text(
                    row.phase == RehearsalPhase.planned
                        ? '가상 접수 확인 전'
                        : '가상 접수 기록 있음',
                    style: DsTextStyles.body,
                  ),
                  if (row.statements[line.id] case final execution?)
                    Text(
                      '가상 체결 ${execution.filledQty}주 · 미체결 ${line.qty - execution.filledQty}주${execution.costs == null ? ' · 비용 미확인' : ''}',
                      style: DsTextStyles.body,
                    ),
                ],
                if (amounts != null)
                  Text(
                    '비용 USD ${amounts.fees} · 실현 USD ${amounts.realized} · 인출 예정 USD ${amounts.withdrawal}',
                    style: DsTextStyles.body,
                  )
                else
                  const Text('정산 전', style: DsTextStyles.body),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
