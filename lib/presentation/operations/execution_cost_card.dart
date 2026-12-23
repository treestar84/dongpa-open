import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/error.dart';
import '../../data/orders/execution_cost_store.dart';
import '../../domain/dongpa/dongpa_settlement.dart';
import '../../providers/execution_cost_provider.dart';
import '../widgets/section_card.dart';

class ExecutionCostCard extends ConsumerStatefulWidget {
  const ExecutionCostCard({super.key});
  @override
  ConsumerState<ExecutionCostCard> createState() => _ExecutionCostCardState();
}

class _ExecutionCostCardState extends ConsumerState<ExecutionCostCard> {
  bool busy = false, all = false;
  String? message;
  Future<void> edit(ExecutionCostCandidate basis) async {
    final input = await showDialog<_CostInput>(
      context: context,
      builder: (_) => _CostDialog(basis),
    );
    if (input == null || !mounted) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await ref
          .read(executionCostStoreProvider)
          .save(
            basis: basis,
            grossUsd: input.gross,
            commissionUsd: input.commission,
            secUsd: input.sec,
            otherUsd: input.other,
            evidence: input.evidence,
            confirmed: true,
          );
      if (mounted) {
        setState(() => message = '비용 증거를 저장했습니다. 실제 원장과 주문 권한은 바뀌지 않았습니다.');
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => message = e is AppError
              ? e.message
              : e is SettlementReviewRequired
              ? e.reason
              : '비용 증거를 저장하지 못했습니다. 다시 읽고 확인하세요.',
        );
      }
    } finally {
      if (mounted) {
        ref.invalidate(executionCostCandidatesProvider);
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(executionCostCandidatesProvider);
    return SectionCard(
      title: '명세 비용 수동 확인 (SOXL)',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '이미 저장된 동파 체결에 명세 비용을 연결합니다. 새 계좌 조회·매매 없이 계산하며, 사용자 확인 자료로 보존합니다. API 비용 자동 정산은 위의 일말 자동 확정에서 확인하세요. 이 수동 입력은 원장을 자동 확정하지 않습니다.',
          ),
          TextButton(
            onPressed: busy
                ? null
                : () => ref.invalidate(executionCostCandidatesProvider),
            child: const Text('저장된 체결 다시 읽기'),
          ),
          if (message != null) Text(message!),
          value.when(
            loading: () => const Text('비용 증거 읽는 중…'),
            error: (e, s) => Text(
              e is AppError ? e.message : '비용 증거를 읽지 못했습니다. 다시 읽기를 시도하세요.',
            ),
            data: (items) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (items.isEmpty)
                  const Text('연결할 동파 SOXL 체결 기록이 없습니다. 외부 거래는 자동 배정하지 않습니다.'),
                for (final item in (all ? items : items.take(20)))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '${item.scope.split(':').take(2).join(' · ')} · ${item.date} · 주문 ${item.orderNo} · ${item.side == 'buy' ? '매수' : '매도'} ${item.qty}/${item.orderQty}주',
                        ),
                        Text(
                          '관측 대금 \$${item.gross} · 비용 이력 ${item.historyCount}건',
                        ),
                        Text(
                          !item.complete
                              ? '부분 체결 · 회차/잔액 확인 필요'
                              : item.costs == null
                              ? (item.historyCount > 0
                                    ? '체결 정정·복원 또는 미선택 증거 · 비용 재확인 필요'
                                    : '비용 미확인')
                              : '확인 비용 \$${item.costs!.total} · ${item.side == 'buy' ? '매수 총지출' : '매도 순유입'} \$${item.netUsd}',
                        ),
                        if (item.costs != null)
                          Text('증빙: ${item.costs!.evidence}'),
                        if (item.history.isNotEmpty)
                          ExpansionTile(
                            key: PageStorageKey(
                              'cost-history-${item.scope}-${item.key}',
                            ),
                            title: const Text('비용 증거 이력'),
                            children: [
                              for (final record in item.history)
                                ListTile(
                                  title: Text(
                                    '${record.$1} · 대금 \$${record.$2.grossUsd}',
                                  ),
                                  subtitle: Text(
                                    '수수료 \$${record.$2.commissionUsd} · SEC \$${record.$2.secUsd} · 기타 \$${record.$2.otherUsd}\n${record.$2.evidence}',
                                  ),
                                ),
                            ],
                          ),
                        OutlinedButton(
                          key: ValueKey('cost-edit-${item.key}'),
                          onPressed: busy || !item.complete
                              ? null
                              : () => edit(item),
                          child: Text(
                            item.costs == null ? '명세 비용 확인' : '비용 수정 확인',
                          ),
                        ),
                      ],
                    ),
                  ),
                if (!all && items.length > 20)
                  TextButton(
                    onPressed: () => setState(() => all = true),
                    child: Text('전체 ${items.length}건 보기'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CostInput {
  const _CostInput(
    this.gross,
    this.commission,
    this.sec,
    this.other,
    this.evidence,
  );
  final String gross, commission, sec, other, evidence;
}

class _CostDialog extends StatefulWidget {
  const _CostDialog(this.basis);
  final ExecutionCostCandidate basis;
  @override
  State<_CostDialog> createState() => _CostDialogState();
}

class _CostDialogState extends State<_CostDialog> {
  final fields = List.generate(5, (_) => TextEditingController());
  bool confirmed = false;
  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('실제 명세 비용 확인'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${widget.basis.date} · ${widget.basis.orderNo} · ${widget.basis.qty}주\n관측 대금 \$${widget.basis.gross}. 평균가 반올림 등으로 명세 총대금이 다르면 저장하지 않습니다.',
          ),
          const Text('없는 비용도 0을 직접 입력하세요. 증빙 참조에는 계좌번호·인증정보를 넣지 마세요.'),
          for (var i = 0; i < fields.length; i++)
            TextField(
              key: ValueKey('cost-input-$i'),
              controller: fields[i],
              maxLength: i == 4 ? 200 : 25,
              keyboardType: i == 4
                  ? TextInputType.text
                  : const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: [
                  '명세 총대금 USD',
                  '수수료 USD',
                  'SEC USD',
                  '기타 비용 USD',
                  '증빙 참조',
                ][i],
              ),
            ),
          CheckboxListTile(
            value: confirmed,
            onChanged: (v) => setState(() => confirmed = v ?? false),
            title: const Text('이 주문의 실제 명세와 모든 비용을 대조했습니다.'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      FilledButton(
        onPressed: confirmed
            ? () => Navigator.pop(
                context,
                _CostInput(
                  fields[0].text.trim(),
                  fields[1].text.trim(),
                  fields[2].text.trim(),
                  fields[3].text.trim(),
                  fields[4].text.trim(),
                ),
              )
            : null,
        child: const Text('비용 증거 저장'),
      ),
    ],
  );
}
