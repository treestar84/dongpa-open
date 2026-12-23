import 'package:flutter/material.dart';

import '../../core/error.dart';
import '../../domain/account/account_models.dart';
import '../../domain/dongpa/dongpa_holding_adjustment.dart';
import '../../domain/dongpa/dongpa_settlement.dart';

typedef StatementAdjustment = ({String amount, String evidence});

/// Projects an absolute ending balance into the review form. Only the parent
/// review can commit a checkpoint after validating the latest observation.
class StatementAdjustmentDialog extends StatefulWidget {
  const StatementAdjustmentDialog({
    super.key,
    required this.balance,
    required this.comparison,
    this.lotShares,
  });

  final AccountBalance balance;
  final String comparison;
  // Null adjusts cash only. Zero closes the selected lot in the draft.
  final int? lotShares;

  @override
  State<StatementAdjustmentDialog> createState() =>
      _StatementAdjustmentDialogState();
}

class _StatementAdjustmentDialogState extends State<StatementAdjustmentDialog> {
  final _total = TextEditingController();
  final _principal = TextEditingController();
  TextEditingController get _amount => _itemized ? _principal : _total;
  final _fees = TextEditingController();
  final _source = TextEditingController();
  bool _itemized = false;

  @override
  void dispose() {
    _total.dispose();
    _principal.dispose();
    _fees.dispose();
    _source.dispose();
    super.dispose();
  }

  Widget _input(
    String label,
    TextEditingController ctrl, {
    bool money = true,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      controller: ctrl,
      minLines: 1,
      maxLines: money ? 1 : 3,
      keyboardType: money
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final qty = widget.lotShares;
    final cash = qty == null;
    final needsAmount = qty != 0;
    String? amount, error;
    if (!needsAmount) {
      amount = '0';
    } else if (_amount.text.trim().isNotEmpty &&
        (cash || !_itemized || _fees.text.trim().isNotEmpty)) {
      try {
        final candidate = cash
            ? cashAfterOutsideAllocation(
                widget.balance,
                _amount.text,
              ).toString()
            : statementLotCost(
                _amount.text,
                feesUsd: _itemized ? _fees.text : null,
              ).toString();
        reviewedOperatingUsd(candidate);
        amount = candidate;
      } on BusinessError catch (e) {
        error = e.message;
      } on SettlementReviewRequired catch (e) {
        error = e.reason;
      }
    }
    final preview = cash ? '조정 후 동파 현금' : '조정 후 잔여 취득원가';
    final source = _source.text.trim();
    return AlertDialog(
      scrollable: true,
      title: Text(cash ? '실제 예수금으로 현금 조정' : '실제 보유로 회차 조정'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.comparison),
          if (cash) ...[
            const Text(
              '증권사에 비용과 매매대금이 반영된 USD 예수금에서 다른 용도로 남길 현금을 뺍니다. 전액을 동파에 쓸 때는 0을 입력하세요.',
            ),
            _input('동파 외 현금 (USD)', _amount),
          ] else if (qty == 0)
            const Text('이 회차의 남은 수량은 0주입니다. 반영하면 입력 중인 원장에서 이 회차를 제거합니다.')
          else ...[
            const Text(
              '이 회차에 남은 주식의 명세 금액을 입력하세요. 일부 매도했다면 매도 후 남은 원가를 사용하세요.',
            ),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('비용 포함 총액'),
                  selected: !_itemized,
                  onSelected: (_) => _changeMode(false),
                ),
                ChoiceChip(
                  label: const Text('대금과 비용 입력'),
                  selected: _itemized,
                  onSelected: (_) => _changeMode(true),
                ),
              ],
            ),
            _input(_itemized ? '잔여 매입대금 (USD)' : '잔여 총원가 (USD)', _amount),
            if (_itemized) _input('잔여 매수비용 (USD)', _fees),
          ],
          _input('명세·조정 사유', _source, money: false),
          const SizedBox(height: 12),
          if (error != null)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (amount != null)
            Text(
              '$preview  USD $amount',
              style: Theme.of(context).textTheme.titleSmall,
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('돌아가기'),
        ),
        FilledButton(
          onPressed: amount == null || source.isEmpty
              ? null
              : () {
                  final detail = cash
                      ? '동파 외 현금 USD ${_amount.text.trim()}'
                      : qty == 0
                      ? '전량 처분 · 잔여 0주'
                      : _itemized
                      ? '잔여 매입대금 USD ${_amount.text.trim()} + 매수비용 USD ${_fees.text.trim()}'
                      : '비용 포함 잔여원가 USD $amount';
                  Navigator.pop<StatementAdjustment>(context, (
                    amount: amount!,
                    evidence: '$source · $detail',
                  ));
                },
          child: const Text('입력에 반영'),
        ),
      ],
    );
  }

  void _changeMode(bool itemized) {
    if (itemized == _itemized) return;
    setState(() => _itemized = itemized);
  }
}
