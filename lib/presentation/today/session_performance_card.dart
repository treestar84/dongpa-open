import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/performance/session_performance.dart';
import '../../providers/session_provider.dart';
import '../design_system/ds_tokens.dart';
import '../theme/colors.dart';
import '../widgets/performance_evidence.dart';
import '../widgets/section_card.dart';

class SessionPerformanceCard extends ConsumerWidget {
  const SessionPerformanceCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final observed = ref.watch(sessionPerformanceAutoRecordProvider);
    if (observed.isLoading) return const SizedBox.shrink();
    final result = observed.hasError
        ? const PerformanceResult.deferred(PerformanceHold.source)
        : observed.asData?.value;
    if (result == null) return const SizedBox.shrink();
    final entry = result.entry;
    final partial = result.status == PerformanceStatus.checklistFailed;
    final recorded = result.status == PerformanceStatus.saved;
    final label = switch (result.status) {
      PerformanceStatus.deferred => '자동 기록 보류',
      PerformanceStatus.saveFailed => '기록 저장 실패',
      PerformanceStatus.checklistFailed => '기록 저장됨 · 완료 표시 실패',
      PerformanceStatus.saved => '자동 저장 완료',
    };
    final message = switch (result.reason) {
      PerformanceHold.calendar => '내장 달력에서 가격 기준 거래일을 확인할 수 없습니다.',
      PerformanceHold.calculation => '계산일이 미국 거래일과 다릅니다. 오늘 자료를 새로 확인하세요.',
      PerformanceHold.price => '마감 전에는 직전 거래일 종가, 마감 후에는 당일 종가가 필요합니다.',
      PerformanceHold.figures => '계산한 자산·현금·수량 또는 손익을 확인하세요.',
      PerformanceHold.source => '계좌 설정과 계산 자료를 확인하세요.',
      PerformanceHold.sessionChanged => '계좌, 시각 또는 저장한 근거가 바뀌었습니다.',
      PerformanceHold.strongerRecord => '같은 날의 마감 후 기록을 유지했습니다.',
      null when partial => '성과 기록은 유지하고 이 계좌의 완료 표시만 다시 시도합니다.',
      null when !recorded => '저장 공간을 확인하세요. 손상된 기록은 복구 전까지 덮어쓰지 않습니다.',
      null => '증권사별 전략 계산 기록입니다. 실제 계좌 손익과 구분하세요.',
    };
    return SectionCard(
      key: const ValueKey('today-session-performance'),
      title: 'SOXL 모의 성과',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              label,
              style: DsTextStyles.value.copyWith(
                color: recorded ? AppColors.statusOk : AppColors.warning,
              ),
            ),
          ),
          if (entry != null) ...[
            const SizedBox(height: 8),
            Text(performanceEvidenceLabel(entry), style: DsTextStyles.body),
          ],
          const SizedBox(height: 6),
          Text(message, style: DsTextStyles.body),
          if (partial ||
              result.status == PerformanceStatus.saveFailed ||
              result.reason == PerformanceHold.sessionChanged)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('session-performance-retry'),
                onPressed: () {
                  if (partial) {
                    ref.invalidate(sessionPerformanceAutoRecordProvider);
                  } else {
                    ref.invalidate(sessionNowEtProvider);
                    ref.invalidate(sessionPerformanceWriteProvider);
                  }
                },
                child: Text(partial ? '완료 표시 다시 시도' : '기록 다시 시도'),
              ),
            ),
        ],
      ),
    );
  }
}
