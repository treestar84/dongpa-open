import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/dongpa/dongpa_operating_store.dart';

const _kindLabels = {
  UsdMovementKind.rpPurchase: 'RP 매수 (현금 감소)',
  UsdMovementKind.rpRedemption: 'RP 상환 (현금 증가)',
  UsdMovementKind.deposit: '외부 입금',
  UsdMovementKind.withdrawal: '외부 출금',
};

class UsdMovementAttestation {
  const UsdMovementAttestation(this.rows, this.reference);
  final List<UsdCashMovement> rows;
  final String reference;
}

/// Human statement entry; this dialog performs no broker call or cash transfer.
class UsdMovementDialog extends StatefulWidget {
  const UsdMovementDialog({
    super.key,
    required this.fromAt,
    required this.throughAt,
    required this.cashUsd,
    this.recorded = const [],
  });
  final DateTime fromAt, throughAt;
  final double cashUsd;
  final List<UsdCashMovement> recorded;
  @override
  State<UsdMovementDialog> createState() => _UsdMovementDialogState();
}

class _MovementInput {
  UsdMovementKind kind = UsdMovementKind.rpRedemption;
  UsdMovementOwner owner = UsdMovementOwner.outside;
  final fields = {
    for (final k in [
      'id',
      'at',
      'principal',
      'cycle',
      'interest',
      'tax',
      'fee',
    ])
      k: TextEditingController(
        text: const {'interest', 'tax', 'fee'}.contains(k) ? '0' : '',
      ),
  };
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
  }

  UsdCashMovement value() => UsdCashMovement.fromJson(
    UsdCashMovement(
      id: fields['id']!.text.trim(),
      postedAt: DateFormat('yyyy-MM-dd HH:mm:ss')
          .parseStrict(fields['at']!.text.trim(), true)
          .subtract(const Duration(hours: 9)),
      kind: kind,
      owner: owner,
      principalUsd: fields['principal']!.text.trim(),
      cycleId: fields['cycle']!.text.trim(),
      interestUsd: kind == UsdMovementKind.rpRedemption
          ? fields['interest']!.text.trim()
          : '0',
      taxUsd: kind == UsdMovementKind.rpRedemption
          ? fields['tax']!.text.trim()
          : '0',
      feeUsd: kind == UsdMovementKind.rpRedemption
          ? fields['fee']!.text.trim()
          : '0',
    ).toJson(),
  );
}

class _UsdMovementDialogState extends State<UsdMovementDialog> {
  final _inputs = [_MovementInput()];
  final _reference = TextEditingController();
  bool _checked = false;
  String? _error;
  String _kst(DateTime d) => DateFormat(
    'yyyy-MM-dd HH:mm:ss',
  ).format(d.toUtc().add(const Duration(hours: 9)));
  @override
  void dispose() {
    for (final i in _inputs) {
      i.dispose();
    }
    _reference.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final rows = [...widget.recorded, ..._inputs.map((i) => i.value())];
      if (!_checked ||
          _reference.text.trim().isEmpty ||
          rows.map((r) => r.id).toSet().length != rows.length ||
          rows.any(
            (r) =>
                !r.postedAt.isAfter(widget.fromAt) ||
                r.postedAt.isAfter(widget.throughAt),
          )) {
        throw const FormatException('기간·중복·전체 명세 확인');
      }
      Navigator.pop(
        context,
        UsdMovementAttestation(rows, _reference.text.trim()),
      );
    } catch (_) {
      setState(() => _error = '거래 ID·USD 금액·게시 시각·소유권·전체 기간 확인을 점검하세요.');
    }
  }

  Widget _field(_MovementInput i, String key, String label, {String? hint}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: i.fields[key],
          keyboardType:
              const {'principal', 'interest', 'tax', 'fee'}.contains(key)
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            isDense: true,
          ),
        ),
      );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('USD RP·입출금 명세 확인'),
    scrollable: true,
    content: SizedBox(
      width: 520,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '한국시각 ${_kst(widget.fromAt)} 이후부터 ${_kst(widget.throughAt)}까지\n조회된 USD 예수금 \$${widget.cashUsd.toStringAsFixed(2)}',
          ),
          const SizedBox(height: 8),
          const Text(
            '증권사 명세의 실제 USD 게시 금액을 기록합니다. RP를 매도하거나 서비스를 변경하는 기능은 아닙니다. 원화 평가액을 입력하지 마세요.\n'
            '소유권이 섞였거나 원금이 불명확하면 실제 회차·잔액을 다시 확인하세요. 동파 RP는 같은 기간의 매수와 동일 원금 전액 상환이 모두 필요합니다. 이자·세금은 동파 손익에서 분리합니다.\n'
            '조회 후 5분을 넘기거나 계좌가 변경되면 저장하지 않습니다.',
            style: TextStyle(fontSize: 12),
          ),
          for (final r in widget.recorded)
            Text(
              '보존: ${r.id} · ${_kindLabels[r.kind]} · \$${r.principalUsd} (수정 불가)',
            ),
          for (final entry in _inputs.asMap().entries)
            Card(
              key: ObjectKey(entry.value),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text('USD 이동 ${entry.key + 1}')),
                        if (_inputs.length > 1)
                          IconButton(
                            tooltip: '새 입력 제거',
                            onPressed: () {
                              setState(() => _inputs.remove(entry.value));
                              entry.value.dispose();
                            },
                            icon: const Icon(Icons.close),
                          ),
                      ],
                    ),
                    DropdownButtonFormField<UsdMovementKind>(
                      initialValue: entry.value.kind,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '이동 종류'),
                      items: [
                        for (final k in UsdMovementKind.values)
                          DropdownMenuItem(
                            value: k,
                            child: Text(_kindLabels[k]!),
                          ),
                      ],
                      onChanged: (v) => setState(() {
                        entry.value.kind = v!;
                        if (v == UsdMovementKind.deposit ||
                            v == UsdMovementKind.withdrawal) {
                          entry.value.owner = UsdMovementOwner.outside;
                        }
                      }),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<UsdMovementOwner>(
                      key: ValueKey(
                        '${entry.value.hashCode}:${entry.value.owner}',
                      ),
                      initialValue: entry.value.owner,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: '원금 소유 배정'),
                      items: const [
                        DropdownMenuItem(
                          value: UsdMovementOwner.outside,
                          child: Text('동파 외 자금'),
                        ),
                        DropdownMenuItem(
                          value: UsdMovementOwner.dongpa,
                          child: Text('현재 동파 배정 원금'),
                        ),
                      ],
                      onChanged:
                          entry.value.kind == UsdMovementKind.deposit ||
                              entry.value.kind == UsdMovementKind.withdrawal
                          ? null
                          : (v) => setState(() => entry.value.owner = v!),
                    ),
                    const SizedBox(height: 8),
                    _field(entry.value, 'id', '명세의 고유 거래 ID (계좌번호 제외)'),
                    _field(
                      entry.value,
                      'at',
                      '게시 시각 (한국시각)',
                      hint: '2026-10-11 05:50:00',
                    ),
                    _field(entry.value, 'principal', '실제 원금 (USD)'),
                    if (entry.value.owner == UsdMovementOwner.dongpa)
                      _field(entry.value, 'cycle', '동일 RP 왕복 ID (매수·상환에 같은 값)'),
                    if (entry.value.kind == UsdMovementKind.rpRedemption) ...[
                      _field(entry.value, 'interest', '이자 (USD, 없으면 0)'),
                      _field(entry.value, 'tax', '원천징수 세금 (USD, 없으면 0)'),
                      _field(entry.value, 'fee', '수수료 (USD, 없으면 0)'),
                    ],
                  ],
                ),
              ),
            ),
          OutlinedButton(
            onPressed: () => setState(() => _inputs.add(_MovementInput())),
            child: const Text('USD 이동 추가'),
          ),
          TextField(
            controller: _reference,
            decoration: const InputDecoration(
              labelText: '확인한 명세 이름·메모 (계좌정보 제외)',
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('위 기간의 모든 USD 이동·게시 금액·원금 소유권을 확인했습니다.'),
            value: _checked,
            onChanged: (v) => setState(() => _checked = v ?? false),
          ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('돌아가기'),
      ),
      FilledButton(
        onPressed: _checked ? _submit : null,
        child: const Text('명세 증거 기록'),
      ),
    ],
  );
}
