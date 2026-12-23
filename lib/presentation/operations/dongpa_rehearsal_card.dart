import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/dongpa/dongpa_rehearsal.dart';
import '../../providers/dongpa_rehearsal_provider.dart';
import '../widgets/section_card.dart';

class DongpaRehearsalCard extends ConsumerStatefulWidget {
  const DongpaRehearsalCard({super.key});
  @override
  ConsumerState<DongpaRehearsalCard> createState() =>
      _DongpaRehearsalCardState();
}

class _DongpaRehearsalCardState extends ConsumerState<DongpaRehearsalCard>
    with WidgetsBindingObserver {
  late final DongpaRehearsalController controller;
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
    if (!TickerMode.valuesOf(context).enabled) unawaited(controller.pause());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(controller.pause());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(controller.pause());
    super.dispose();
  }

  String label(RehearsalScenario value) => switch (value) {
    RehearsalScenario.normal => '정상 연속 운용',
    RehearsalScenario.partialFill => '부분 체결 중단',
    RehearsalScenario.missingCosts => '비용 누락 중단',
    RehearsalScenario.balanceMismatch => '잔액 불일치 중단',
    RehearsalScenario.unknownReceipt => '접수 불명 중단',
  };
  @override
  Widget build(BuildContext context) {
    final value = ref.watch(dongpaRehearsalControllerProvider);
    return SectionCard(
      title: '오프라인 일일 자동 운용 검증',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '합성 시세 15거래일을 가상 시계로 빠르게 진행합니다. 실제 주문·계좌 조회 없이 이 장치 안에서만 실행하며, 실제 자산이나 브로커 수수료를 뜻하지 않습니다.',
          ),
          value.when(
            loading: () => const Text('검증 원장 읽는 중…'),
            error: (e, s) => Column(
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
              final resumable = session != null && session.status == 'paused';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButton<RehearsalScenario>(
                    isExpanded: true,
                    value: scenario,
                    onChanged: running
                        ? null
                        : (v) => setState(() => scenario = v!),
                    items: [
                      for (final s in RehearsalScenario.values)
                        DropdownMenuItem(value: s, child: Text(label(s))),
                    ],
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: sellPriority,
                    onChanged: running
                        ? null
                        : (v) => setState(() => sellPriority = v ?? false),
                    title: const Text('매도 우선 · 같은 날 매수 억제 제약도 검증'),
                  ),
                  const Text(
                    '고정 가상 원금 \$13,000 · 매수 건당/일일 원금 한도 \$3,000 · 일일 6건. 수수료 0.07%, SEC 0은 이 검증의 가정입니다.',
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
                  if (session != null) ...[
                    Text(
                      '상태: ${switch (session.status) {
                        'running' => '가상 시계 자동 진행 중',
                        'completed' => '15거래일 검증 완료',
                        'review' => '사람 확인 대기',
                        _ => '정지',
                      }} · ${session.cursor}/${session.definition.days.length}거래일',
                    ),
                    Text(
                      '가상 현금 \$${session.ledger.state.cash.toStringAsFixed(2)} · 보유 ${session.ledger.state.holdingQty}주 · 정산 완료 가정 비용 \$${view.totalFees}',
                    ),
                    if (session.message != null) Text(session.message!),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          key: const ValueKey('start-offline-rehearsal'),
                          onPressed: resumable
                              ? () => controller.start()
                              : null,
                          child: const Text('가상 시계 자동 진행'),
                        ),
                        OutlinedButton(
                          onPressed: resumable
                              ? () => controller.start(continuous: false)
                              : null,
                          child: const Text('한 단계 실행'),
                        ),
                        TextButton(
                          onPressed: running ? controller.pause : null,
                          child: const Text('중지'),
                        ),
                      ],
                    ),
                    for (final row in view.days.reversed.take(5)) _day(row),
                  ],
                  const Text(
                    '화면 이탈·백그라운드·재시작·복원 시 정지합니다. 부분 체결·비용 누락 등은 확인 대기로 남습니다. 실제 비용 자동 수집과 실전 무인 매매는 연결되어 있지 않습니다.',
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _day(Map<String, Object?> row) {
    final payload = jsonDecode(row['payload'] as String) as Map;
    final settlement = payload['settlement'] as Map?;
    final status = row['phase'] == 'completed'
        ? '정산 완료'
        : row['phase'] == 'accepted'
        ? '가상 접수'
        : '계획 저장';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        '${row['trading_date']} · $status${payload['buySuppressed'] == true ? ' · 매수 억제' : ''}'
        '${settlement == null ? '' : ' · 비용 \$${settlement['feesUsd']} / 실현 \$${settlement['realizedUsd']} / 인출 예정 \$${settlement['withdrawalPlannedUsd']}'}',
      ),
    );
  }
}
