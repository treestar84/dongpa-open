import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/dongpa/dongpa_execution_exception.dart';
import '../../domain/strategy/kis_self_trade_guard.dart';
import '../../providers/dongpa_provider.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';

/// 집행예외(ADR-0008) 수동 기록·정정 카드. 자전가드 마스터 + 누락보정 토글이
/// 모두 켜졌을 때만 노출한다 — off면 렌더링 자체가 없다(기존 화면 불변).
class DongpaExecutionExceptionCard extends ConsumerWidget {
  const DongpaExecutionExceptionCard({super.key});

  static String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

  Future<DateTime?> _pickDate(BuildContext context, String helpText) {
    final now = DateTime.now();
    return showDatePicker(
      context: context,
      helpText: helpText,
      initialDate: DateTime(now.year, now.month, now.day),
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year, now.month, now.day),
    );
  }

  Future<void> _recordBuySkipped(BuildContext context, WidgetRef ref) async {
    final date = await _pickDate(context, '매수 누락일');
    if (date == null) return;
    await ref
        .read(dongpaExecutionExceptionStoreProvider)
        .append(
          DongpaExecutionException(
            id: DongpaExecutionException.buySkippedId('dongpa_soxl', date),
            type: DongpaExecutionExceptionType.buySkipped,
            date: DongpaExecutionException.dayKey(date),
            reason: 'manual',
          ),
        );
    ref.invalidate(dongpaExecutionExceptionsProvider);
    ref.invalidate(dongpaStateProvider);
  }

  Future<void> _recordSellMissed(BuildContext context, WidgetRef ref) async {
    final buyDate = await _pickDate(context, '포지션 매수일');
    if (buyDate == null || !context.mounted) return;
    final missedDate = await _pickDate(context, '매도 누락일');
    if (missedDate == null) return;
    await ref
        .read(dongpaExecutionExceptionStoreProvider)
        .append(
          DongpaExecutionException(
            id: DongpaExecutionException.sellMissedId(
              'dongpa_soxl',
              buyDate,
              missedDate,
            ),
            type: DongpaExecutionExceptionType.sellMissed,
            date: DongpaExecutionException.dayKey(missedDate),
            positionBuyDate: DongpaExecutionException.dayKey(buyDate),
            reason: 'manual',
          ),
        );
    ref.invalidate(dongpaExecutionExceptionsProvider);
    ref.invalidate(dongpaStateProvider);
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    DongpaExecutionException exception,
  ) async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.surface,
            title: const Text(
              '기록 삭제',
              style: TextStyle(
                color: AppColors.warning,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Text(
              _label(exception),
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('닫기'),
              ),
              ElevatedButton(
                key: ValueKey('execution-exception-delete-${exception.id}'),
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.warning,
                ),
                child: const Text('삭제', style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    await ref.read(dongpaExecutionExceptionStoreProvider).remove(exception.id);
    ref.invalidate(dongpaExecutionExceptionsProvider);
    ref.invalidate(dongpaStateProvider);
  }

  static String _label(DongpaExecutionException e) {
    final reason = e.reason == 'self_trade_guard' ? '자전가드' : '수동';
    return switch (e.type) {
      DongpaExecutionExceptionType.buySkipped =>
        '${_iso(e.date)} 매수 스킵 · $reason',
      DongpaExecutionExceptionType.sellMissed =>
        '${_iso(e.positionBuyDate!)} 매수분 → ${_iso(e.date)} 매도 누락 · $reason',
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guard =
        ref.watch(kisSelfTradeGuardProvider).valueOrNull ??
        KisSelfTradeGuardSettings.defaults;
    if (!guard.missedActionAdjustActive) return const SizedBox.shrink();

    final exceptions =
        ref.watch(dongpaExecutionExceptionsProvider).valueOrNull ??
        const <DongpaExecutionException>[];

    return SectionCard(
      key: const ValueKey('dongpa-execution-exception-card'),
      title: '집행예외',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (exceptions.isEmpty)
            const Text(
              '기록 없음',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          else
            for (final exception in exceptions)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _label(exception),
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('execution-exception-remove-${exception.id}'),
                    icon: const Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: AppColors.textMuted,
                    ),
                    onPressed: () => _remove(context, ref, exception),
                  ),
                ],
              ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('execution-exception-add-buy-skipped'),
                  onPressed: () => _recordBuySkipped(context, ref),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                  ),
                  child: const Text('매수 누락 기록'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('execution-exception-add-sell-missed'),
                  onPressed: () => _recordSellMissed(context, ref),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                  ),
                  child: const Text('매도 누락 기록'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
