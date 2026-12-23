import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/date_format.dart';
import '../../core/trading_date.dart';
import '../../core/error.dart';
import '../../data/dongpa/dongpa_operating_store.dart';
import '../../data/kiwoom/kiwoom_endpoints.dart' show kiwoomUsOrderSpecVerified;
import '../../domain/orders/order_execution_policy.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../domain/orders/us_order_session.dart';
import '../../domain/account/kis_rp_guidance.dart';
import '../../providers/broker_provider.dart';
import '../../providers/regime_provider.dart';
import '../../providers/dongpa_automation_provider.dart';
import '../../providers/dongpa_close_provider.dart'
    show dongpaRecoveryStopEpochProvider;
import '../widgets/section_card.dart';

class DongpaAutomationCard extends ConsumerStatefulWidget {
  const DongpaAutomationCard({super.key});
  @override
  ConsumerState<DongpaAutomationCard> createState() =>
      _DongpaAutomationCardState();
}

class _DongpaAutomationCardState extends ConsumerState<DongpaAutomationCard> {
  bool _busy = false;
  String? _error;
  Future<void> _approve() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final epoch = ref.read(dongpaRecoveryStopEpochProvider);
    try {
      final scope = await ref.read(orderAccountScopeProvider.future);
      final config = await ref.read(dongpaEffectiveConfigProvider.future);
      final accountStatus = await ref.read(
        activeBrokerConfigStatusProvider.future,
      );
      final now = ref.read(orderClockProvider)();
      final target = dateCompact(nextUsOrderSession(now));
      if (scope == null || scope.environment != 'live') {
        throw const BusinessError('실전 계좌를 먼저 확인하세요.');
      }
      if (scope.broker == BrokerId.kiwoom && !kiwoomUsOrderSpecVerified) {
        throw const BusinessError('키움 미국주식 실전 주문 검증 전에는 자동 주문을 승인할 수 없습니다.');
      }
      final controller = ref.read(dongpaAutomationProvider.notifier);
      if (!mounted) return;
      final policy = await showDialog<OrderExecutionPolicy>(
        context: context,
        builder: (_) => _PolicyDialog(
          date: target,
          koreanDate: dateCompact(now.toUtc().add(const Duration(hours: 9))),
          config: config,
          broker:
              '실전 · ${scope.broker.displayName} · ${accountStatus.accountMask ?? "계좌 표시 확인 필요"}',
          create: (last, money, qty, count) => OrderExecutionPolicy(
            scope: scope.key,
            configHash: operatingDigest(config.toJson()),
            firstDate: target,
            lastDate: last,
            dailyBuyCents: availableCashCents(money),
            maxQty: qty,
            dailyOrders: count,
            approvedAt: ref.read(orderClockProvider)(),
          ),
        ),
      );
      if (policy == null || !mounted) return;
      if (epoch != ref.read(dongpaRecoveryStopEpochProvider) ||
          !identical(controller, ref.read(dongpaAutomationProvider.notifier))) {
        throw const BusinessError('화면 복귀 또는 설정 변경 후에는 자동 주문 범위를 다시 승인하세요.');
      }
      await controller.approveAndStart(policy);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is AppError
              ? e.message
              : '자동 주문 승인을 완료하지 못했습니다. 입력값·계좌·원장을 확인하세요.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(dongpaAutomationProvider);
    final account = ref.watch(orderAccountScopeProvider).valueOrNull;
    return SectionCard(
      title: '동파 자동 주문 · 사전 승인',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '승인 기간 동안 정규장 마감 20분 전부터 실제 원장의 계획 주문을 확인합니다. 앱 내 화면 이동은 가능하며, 백그라운드·종료 후에는 다시 승인해야 합니다.',
          ),
          const Text(
            '낮에 검토한 계획 저장과 별도로, 여기서 범위를 승인하면 앱을 열어 둔 동안 주문별 추가 확인 없이 전송할 수 있습니다. 미국 거래일과 한도를 확인하세요.',
          ),
          if (account?.broker == BrokerId.kis)
            const Text(kisRpRepurchaseGuidance),
          Text(state.running ? '자동 주문 세션 실행 중' : '자동 주문 정지'),
          Text(state.message),
          const Text('중지하면 새 자동 주문 전송을 차단합니다. 이미 접수된 주문과 보유분은 유지됩니다.'),
          if (_error != null) Text(_error!),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: _busy || state.running ? null : _approve,
                child: Text(_busy ? '확인 중…' : '한도 확인·자동 주문 승인'),
              ),
              TextButton(
                onPressed: state.running
                    ? () => ref.read(dongpaAutomationProvider.notifier).stop()
                    : null,
                child: const Text('자동 주문 중지'),
              ),
            ],
          ),
          const Text(
            '현재 KIS 정책에서는 같은 거래일 SOXL 매수·매도 주문이 함께 계획되면 매도만 제출하고 매수 미집행을 기록합니다. HALT·키움 실전 차단·회차 확인 보류는 유지됩니다. 결과불명·거절·부분 체결은 자동 재주문하지 않습니다. 매도 주문은 실제 보유 회차 수량으로 제한합니다.',
          ),
        ],
      ),
    );
  }
}

class _PolicyDialog extends StatefulWidget {
  const _PolicyDialog({
    required this.date,
    required this.create,
    required this.broker,
    required this.koreanDate,
    required this.config,
  });
  final String date, broker, koreanDate;
  final DongpaConfig config;
  final OrderExecutionPolicy Function(String, double, int, int) create;
  @override
  State<_PolicyDialog> createState() => _PolicyDialogState();
}

class _PolicyDialogState extends State<_PolicyDialog> {
  late final end = TextEditingController(text: widget.date);
  final money = TextEditingController(),
      qty = TextEditingController(),
      count = TextEditingController();
  bool accepted = false;
  String? inputError;
  final edited = <TextEditingController>{};
  late final firstDate = parseTradingDate(widget.date);
  late final lastDate = firstDate.add(
    const Duration(days: OrderExecutionPolicy.maxDateSpanDays),
  );

  void _change(TextEditingController field) => setState(() {
    edited.add(field);
    accepted = false;
    inputError = null;
  });

  String? get _dateError {
    try {
      final selected = parseTradingDate(end.text.trim());
      if (!selected.isBefore(firstDate) && !selected.isAfter(lastDate)) {
        return null;
      }
      return '${dateDash(firstDate)} ~ ${dateDash(lastDate)} 사이에서 선택하세요.';
    } on FormatException {
      return '유효한 미국 날짜를 YYYYMMDD로 입력하세요.';
    }
  }

  String? get _moneyError {
    final raw = money.text.trim();
    if (!RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(raw)) {
      return '양수 금액을 소수점 두 자리 이내로 입력하세요.';
    }
    final amount = double.tryParse(raw);
    if (amount == null ||
        !amount.isFinite ||
        amount <= 0 ||
        amount > OrderExecutionPolicy.maxDailyBuyCents / 100) {
      return '허용 범위 내 양수 USD 금액을 입력하세요.';
    }
    return null;
  }

  String? _integerError(TextEditingController field, int max) {
    final raw = field.text.trim();
    final v = RegExp(r'^\d+$').hasMatch(raw) ? int.tryParse(raw) : null;
    return v != null && v > 0 && v <= max ? null : '1 ~ $max 사이의 정수를 입력하세요.';
  }

  bool get valid =>
      _dateError == null &&
      _moneyError == null &&
      _integerError(qty, OrderExecutionPolicy.maxOrderQty) == null &&
      _integerError(count, OrderExecutionPolicy.maxDailyOrders) == null;

  Future<void> _pickEnd() async {
    final first = DateTime(firstDate.year, firstDate.month, firstDate.day);
    final last = DateTime(lastDate.year, lastDate.month, lastDate.day);
    final initial = _dateError == null
        ? parseTradingDate(end.text.trim())
        : first;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: first,
      lastDate: last,
      helpText: '승인 종료일 · 미국 날짜',
      confirmText: '선택',
      cancelText: '닫기',
    );
    if (picked == null || !mounted || end.text == dateCompact(picked)) return;
    end.text = dateCompact(picked);
    _change(end);
  }

  void _confirm() {
    if (!accepted || !valid) return;
    try {
      Navigator.pop(
        context,
        widget.create(
          end.text.trim(),
          double.parse(money.text.trim()),
          int.parse(qty.text.trim()),
          int.parse(count.text.trim()),
        ),
      );
    } on BusinessError catch (e) {
      setState(() => inputError = e.message);
    }
  }

  @override
  void dispose() {
    end.dispose();
    money.dispose();
    qty.dispose();
    count.dispose();
    super.dispose();
  }

  void _applyDayPreset(int addDays) {
    final target = firstDate.add(Duration(days: addDays));
    final clamped = target.isAfter(lastDate) ? lastDate : target;
    end.text = dateCompact(clamped);
    _change(end);
  }

  int? get _seedCents {
    final config = widget.config;
    if (config.seedSplit <= 0 ||
        !config.initialCapital.isFinite ||
        config.initialCapital <= 0) {
      return null;
    }
    try {
      final cents =
          availableCashCents(config.initialCapital) ~/ config.seedSplit;
      return cents > 0 && cents <= OrderExecutionPolicy.maxDailyBuyCents
          ? cents
          : null;
    } on BusinessError {
      return null;
    }
  }

  void _applySeedLimitPreset() {
    final cents = _seedCents;
    if (cents == null) return;
    money.text = (cents / 100).toStringAsFixed(2);
    _change(money);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('실제 자동 주문 범위 승인'),
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
    titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
    contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.broker, style: Theme.of(context).textTheme.titleMedium),
        const Text('동파 SOXL V1'),
        const SizedBox(height: 4),
        Text(
          '한국 승인일 ${displayTradingDate(widget.koreanDate)} · 대상 미국 거래일 ${displayTradingDate(widget.date)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 10),
        const Text('승인 기간 · 시작일 포함'),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final days in [1, 7, 28])
              ChoiceChip(
                key: ValueKey('policy-days-$days'),
                label: Text('$days일'),
                selected:
                    dateCompact(firstDate.add(Duration(days: days - 1))) ==
                    end.text.trim(),
                showCheckmark: false,
                onSelected: (_) => _applyDayPreset(days - 1),
                materialTapTargetSize: MaterialTapTargetSize.padded,
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: end,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
          onChanged: (_) => _change(end),
          decoration: InputDecoration(
            labelText: '종료일 YYYYMMDD (최대 31일)',
            errorText: edited.contains(end) ? _dateError : null,
            errorMaxLines: 3,
            suffixIcon: IconButton(
              tooltip: '종료일 달력 열기',
              icon: const Icon(Icons.calendar_today_outlined),
              onPressed: _pickEnd,
            ),
          ),
        ),
        TextButton.icon(
          key: const ValueKey('policy-fill-one-seed'),
          icon: const Icon(Icons.calculate_outlined, size: 18),
          onPressed: _seedCents == null ? null : _applySeedLimitPreset,
          label: Text(
            _seedCents == null
                ? '1시드 계산 불가'
                : '1시드 금액 입력 · USD ${(_seedCents! / 100).toStringAsFixed(2)}',
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: money,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.next,
          onChanged: (_) => _change(money),
          decoration: InputDecoration(
            labelText: '일일 매수 원금 상한',
            suffixText: 'USD',
            helperText: '1시드 = 초기 원금 ÷ 분할 수 · 수수료 별도',
            helperMaxLines: 3,
            errorText: edited.contains(money) ? _moneyError : null,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: qty,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
          onChanged: (_) => _change(qty),
          decoration: InputDecoration(
            labelText: '주문당 최대 수량',
            suffixText: '주',
            errorText: edited.contains(qty)
                ? _integerError(qty, OrderExecutionPolicy.maxOrderQty)
                : null,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: count,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onChanged: (_) => _change(count),
          decoration: InputDecoration(
            labelText: '하루 최대 주문 시도',
            suffixText: '건',
            errorText: edited.contains(count)
                ? _integerError(count, OrderExecutionPolicy.maxDailyOrders)
                : null,
            errorMaxLines: 3,
          ),
        ),
        const SizedBox(height: 8),
        Consumer(
          builder: (context, ref, _) {
            final usage = ref.watch(dailyOrderUsageProvider(widget.date));
            final used = usage.asData?.value;
            if (used == null) {
              return Text(
                usage.hasError
                    ? '오늘 사용량 조회 실패 · 제출 전 한도를 다시 검사합니다.'
                    : '오늘 사용량 확인 중…',
              );
            }
            final countLimit = int.tryParse(count.text.trim());
            final amount = double.tryParse(money.text.trim());
            final countLeft = countLimit == null || countLimit < 0
                ? '—'
                : (countLimit - used.count).clamp(0, countLimit).toString();
            final cashLeft = _moneyError != null || amount == null
                ? '—'
                : ((availableCashCents(amount) - used.buyCents).clamp(
                            0,
                            availableCashCents(amount),
                          ) /
                          100)
                      .toStringAsFixed(2);
            return Text(
              '대상 거래일 사용 ${used.count}건 · USD ${(used.buyCents / 100).toStringAsFixed(2)}\n입력한 한도에서 남은 주문 $countLeft건 · USD $cashLeft',
            );
          },
        ),
        if (inputError != null)
          Text(
            inputError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (valid)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              '${widget.broker}\n'
              '미국 ${displayTradingDate(widget.date)} ~ ${displayTradingDate(end.text.trim())}\n'
              '매일 원금 USD ${money.text.trim()} · 최대 ${count.text.trim()}건 · 주문당 ${qty.text.trim()}주',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                height: 1.45,
              ),
            ),
          ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: accepted,
          onChanged: valid ? (v) => setState(() => accepted = v == true) : null,
          title: const Text('이 계좌·기간·한도의 실제 매수·매도를 승인합니다.'),
          subtitle: const Text(
            'KIS 매도일에는 매수를 건너뜁니다. 오류 시 중단되며 재시작에는 다시 승인이 필요합니다.',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('닫기'),
      ),
      FilledButton(
        onPressed: accepted && valid ? _confirm : null,
        child: const Text('승인하고 시작'),
      ),
    ],
  );
}
