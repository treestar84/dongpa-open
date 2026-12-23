import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../domain/dongpa/dongpa_sell_logic.dart';
import '../../domain/nyse/nyse_calendar_store.dart';
import '../../domain/dongpa/dongpa_config.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../providers/dongpa_provider.dart';
import '../dongpa_parity/dongpa_daily_price_table.dart';
import '../theme/colors.dart';
import '../design_system/ds_components.dart';
import '../widgets/async_value_view.dart';
import '../widgets/section_card.dart';
import 'ops_shared.dart';

// ── 동파법 설정 카드 ──────────────────────────────────────────────────────────

class DongpaConfigCard extends ConsumerStatefulWidget {
  const DongpaConfigCard({super.key});

  @override
  ConsumerState<DongpaConfigCard> createState() => _DongpaConfigCardState();
}

class _DongpaConfigCardState extends ConsumerState<DongpaConfigCard> {
  final _formKey = GlobalKey<FormState>();
  final _startDateCtrl = TextEditingController();
  final _initialCapitalCtrl = TextEditingController();
  final _seedSplitCtrl = TextEditingController();
  final _safeBuyRateCtrl = TextEditingController();
  final _safeSellRateCtrl = TextEditingController();
  final _safeHoldDaysCtrl = TextEditingController();
  final _aggressiveBuyRateCtrl = TextEditingController();
  final _aggressiveSellRateCtrl = TextEditingController();
  final _aggressiveHoldDaysCtrl = TextEditingController();
  final _renewalPeriodCtrl = TextEditingController();
  final _profitCompoundRateCtrl = TextEditingController();
  final _lossCompoundRateCtrl = TextEditingController();
  final _commissionRateCtrl = TextEditingController();
  final _secFeeRateCtrl = TextEditingController();
  final _withdrawalInitialRateCtrl = TextEditingController();
  final _withdrawalFinalRateCtrl = TextEditingController();
  final _withdrawalMaxYearsCtrl = TextEditingController();
  final _withdrawalExponentCtrl = TextEditingController();
  final _withdrawalStartDateCtrl = TextEditingController();

  bool _changeDateAt6am = false;
  bool _isDirty = false;
  bool _isSaving = false;
  bool _isSyncing = false;
  bool _submitted = false;
  String? _loadedSignature;
  String? _saveMessage;

  @override
  void dispose() {
    _startDateCtrl.dispose();
    _initialCapitalCtrl.dispose();
    _seedSplitCtrl.dispose();
    _safeBuyRateCtrl.dispose();
    _safeSellRateCtrl.dispose();
    _safeHoldDaysCtrl.dispose();
    _aggressiveBuyRateCtrl.dispose();
    _aggressiveSellRateCtrl.dispose();
    _aggressiveHoldDaysCtrl.dispose();
    _renewalPeriodCtrl.dispose();
    _profitCompoundRateCtrl.dispose();
    _lossCompoundRateCtrl.dispose();
    _commissionRateCtrl.dispose();
    _secFeeRateCtrl.dispose();
    _withdrawalInitialRateCtrl.dispose();
    _withdrawalFinalRateCtrl.dispose();
    _withdrawalMaxYearsCtrl.dispose();
    _withdrawalExponentCtrl.dispose();
    _withdrawalStartDateCtrl.dispose();
    super.dispose();
  }

  void _syncFromConfig(DongpaConfig config) {
    final signature = config.toJson().toString();
    if (_isDirty && _loadedSignature != null) return;
    if (_loadedSignature == signature) return;

    _isSyncing = true;
    try {
      _startDateCtrl.text = dateDash(config.startDate);
      _initialCapitalCtrl.text = _formatNumber(config.initialCapital);
      _seedSplitCtrl.text = config.seedSplit.toString();
      _safeBuyRateCtrl.text = _formatPercent(config.safeBuyRate);
      _safeSellRateCtrl.text = _formatPercent(config.safeSellRate);
      _safeHoldDaysCtrl.text = config.safeHoldDays.toString();
      _aggressiveBuyRateCtrl.text = _formatPercent(config.aggressiveBuyRate);
      _aggressiveSellRateCtrl.text = _formatPercent(config.aggressiveSellRate);
      _aggressiveHoldDaysCtrl.text = config.aggressiveHoldDays.toString();
      _renewalPeriodCtrl.text = config.renewalPeriod.toString();
      _profitCompoundRateCtrl.text = _formatPercent(config.profitCompoundRate);
      _lossCompoundRateCtrl.text = _formatPercent(config.lossCompoundRate);
      _commissionRateCtrl.text = _formatPercent(config.commissionRate);
      _secFeeRateCtrl.text = _formatPercent(config.secFeeRate);
      _withdrawalInitialRateCtrl.text = _formatPercent(
        config.withdrawalInitialRate,
      );
      _withdrawalFinalRateCtrl.text = _formatPercent(
        config.withdrawalFinalRate,
      );
      _withdrawalMaxYearsCtrl.text = _formatNumber(config.withdrawalMaxYears);
      _withdrawalExponentCtrl.text = _formatNumber(config.withdrawalExponent);
      _withdrawalStartDateCtrl.text = config.withdrawalStartDate == null
          ? ''
          : dateDash(config.withdrawalStartDate!);
      _changeDateAt6am = config.changeDateAt6am;
      _loadedSignature = signature;
      _isDirty = false;
    } finally {
      _isSyncing = false;
    }
  }

  void _markDirty() {
    if (_isSyncing) return;
    if (_isDirty) return;
    setState(() {
      _isDirty = true;
      _saveMessage = null;
    });
  }

  Future<void> _save() async {
    setState(() => _submitted = true);
    if (!_formKey.currentState!.validate()) return;

    final config = DongpaConfig(
      startDate: _parseDate(_startDateCtrl.text.trim())!,
      initialCapital: _parseDouble(_initialCapitalCtrl.text)!,
      seedSplit: _parseInt(_seedSplitCtrl.text)!,
      safeBuyRate: _parsePercent(_safeBuyRateCtrl.text)!,
      safeSellRate: _parsePercent(_safeSellRateCtrl.text)!,
      safeHoldDays: _parseInt(_safeHoldDaysCtrl.text)!,
      aggressiveBuyRate: _parsePercent(_aggressiveBuyRateCtrl.text)!,
      aggressiveSellRate: _parsePercent(_aggressiveSellRateCtrl.text)!,
      aggressiveHoldDays: _parseInt(_aggressiveHoldDaysCtrl.text)!,
      renewalPeriod: _parseInt(_renewalPeriodCtrl.text)!,
      profitCompoundRate: _parsePercent(_profitCompoundRateCtrl.text)!,
      lossCompoundRate: _parsePercent(_lossCompoundRateCtrl.text)!,
      commissionRate: _parsePercent(_commissionRateCtrl.text)!,
      secFeeRate: _parsePercent(_secFeeRateCtrl.text)!,
      withdrawalInitialRate: _parsePercent(_withdrawalInitialRateCtrl.text)!,
      withdrawalFinalRate: _parsePercent(_withdrawalFinalRateCtrl.text)!,
      withdrawalMaxYears: _parseDouble(_withdrawalMaxYearsCtrl.text)!,
      withdrawalExponent: _parseDouble(_withdrawalExponentCtrl.text)!,
      withdrawalStartDate: _parseOptionalDate(
        _withdrawalStartDateCtrl.text.trim(),
      ),
      changeDateAt6am: _changeDateAt6am,
    );

    setState(() => _isSaving = true);
    try {
      await ref.read(dongpaConfigRepositoryProvider).save(config);
      ref.invalidate(dongpaConfigProvider);
      ref.invalidate(dongpaPriceDataProvider);
      ref.invalidate(dongpaStateProvider);
      if (!mounted) return;
      setState(() {
        _isDirty = false;
        _isSaving = false;
        _saveMessage = '저장됨 — 동파 상태가 새 설정으로 재계산됩니다';
        _loadedSignature = null;
      });
      _syncFromConfig(config);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _saveMessage = '저장 실패: $e';
      });
    }
  }

  void _resetToDefault() {
    setState(() {
      _isDirty = false;
      _loadedSignature = null;
      _saveMessage = null;
    });
    _syncFromConfig(DongpaConfig.defaultConfig);
    setState(() => _isDirty = true);
  }

  @override
  Widget build(BuildContext context) {
    final configValue = ref.watch(dongpaConfigProvider);
    return SectionCard(
      title: '동파법 설정',
      trailing: _isDirty
          ? const Text(
              '미저장',
              style: TextStyle(color: AppColors.warning, fontSize: 11),
            )
          : null,
      child: AsyncValueView<DongpaConfig>(
        value: configValue,
        onRetry: () => ref.invalidate(dongpaConfigProvider),
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (config) {
          _syncFromConfig(config);
          return Form(
            key: _formKey,
            autovalidateMode: _submitted
                ? AutovalidateMode.onUserInteraction
                : AutovalidateMode.disabled,
            onChanged: _markDirty,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ConfigSummary(config: config),
                const SizedBox(height: 16),
                const _ConfigSectionTitle('운용 원장 기준'),
                const SizedBox(height: 10),
                _ConfigTextField(
                  key: const ValueKey('dongpa-config-start-date'),
                  controller: _startDateCtrl,
                  label: '시작일',
                  hint: '2026-01-02',
                  keyboardType: TextInputType.datetime,
                  validator: _validateDate,
                ),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _startDateCtrl,
                  builder: (context, value, _) =>
                      _StartDateTradingDayWarning(dateText: value.text),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  key: const ValueKey('dongpa-config-initial-capital'),
                  controller: _initialCapitalCtrl,
                  label: '시작 금액 (USD)',
                  hint: '10000',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePositiveDouble(v, '시작 금액'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  key: const ValueKey('dongpa-config-seed-split'),
                  controller: _seedSplitCtrl,
                  label: '분할 수',
                  hint: '7',
                  keyboardType: TextInputType.number,
                  validator: (v) => _validatePositiveInt(v, '분할 수'),
                ),
                const SizedBox(height: 16),
                const _ConfigSectionTitle('안전 모드'),
                const SizedBox(height: 10),
                _ConfigTextField(
                  controller: _safeBuyRateCtrl,
                  label: '매수 하락률 (%)',
                  hint: '3',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '매수 하락률'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _safeSellRateCtrl,
                  label: '매도 목표율 (%)',
                  hint: '0.2',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '매도 목표율'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _safeHoldDaysCtrl,
                  label: '보유일',
                  hint: '30',
                  keyboardType: TextInputType.number,
                  validator: (v) => _validatePositiveInt(v, '보유일'),
                ),
                const SizedBox(height: 16),
                const _ConfigSectionTitle('공세 모드'),
                const SizedBox(height: 10),
                _ConfigTextField(
                  controller: _aggressiveBuyRateCtrl,
                  label: '매수 하락률 (%)',
                  hint: '5',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '매수 하락률'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _aggressiveSellRateCtrl,
                  label: '매도 목표율 (%)',
                  hint: '2.5',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '매도 목표율'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _aggressiveHoldDaysCtrl,
                  label: '보유일',
                  hint: '7',
                  keyboardType: TextInputType.number,
                  validator: (v) => _validatePositiveInt(v, '보유일'),
                ),
                const SizedBox(height: 16),
                const _ConfigSectionTitle('갱신/복리'),
                const SizedBox(height: 10),
                _ConfigTextField(
                  controller: _renewalPeriodCtrl,
                  label: '갱신 주기 (거래일)',
                  hint: '10',
                  keyboardType: TextInputType.number,
                  validator: (v) => _validatePositiveInt(v, '갱신 주기'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _profitCompoundRateCtrl,
                  label: '수익 반영률 (%)',
                  hint: '80',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '수익 반영률'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _lossCompoundRateCtrl,
                  label: '손실 반영률 (%)',
                  hint: '30',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '손실 반영률'),
                ),
                const SizedBox(height: 16),
                const _ConfigSectionTitle('수수료/인출'),
                const SizedBox(height: 10),
                _ConfigTextField(
                  controller: _commissionRateCtrl,
                  label: '거래 수수료 (%)',
                  hint: '0.07',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '거래 수수료'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _secFeeRateCtrl,
                  label: 'SEC Fee (%)',
                  hint: '0',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, 'SEC Fee'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _withdrawalInitialRateCtrl,
                  label: '초기 인출률 (%)',
                  hint: '40',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '초기 인출률'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _withdrawalFinalRateCtrl,
                  label: '최종 인출률 (%)',
                  hint: '40',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePercent(v, '최종 인출률'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _withdrawalMaxYearsCtrl,
                  label: '인출 전환 기간 (년)',
                  hint: '10',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePositiveDouble(v, '인출 전환 기간'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _withdrawalExponentCtrl,
                  label: '인출 곡선 지수',
                  hint: '2',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (v) => _validatePositiveDouble(v, '인출 곡선 지수'),
                ),
                const SizedBox(height: 12),
                _ConfigTextField(
                  controller: _withdrawalStartDateCtrl,
                  label: '인출 시작일',
                  hint: 'YYYY-MM-DD (선택)',
                  keyboardType: TextInputType.datetime,
                  validator: _validateOptionalDate,
                ),
                const SizedBox(height: 8),
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _changeDateAt6am,
                    activeThumbColor: AppColors.accent,
                    title: const Text(
                      '오전 6시 기준 날짜 변경',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                      ),
                    ),
                    onChanged: (v) {
                      setState(() {
                        _changeDateAt6am = v;
                        _isDirty = true;
                        _saveMessage = null;
                      });
                    },
                  ),
                ),
                if (_saveMessage != null) ...[
                  const SizedBox(height: 8),
                  ResultBanner(
                    message: _saveMessage!,
                    isOk: !_saveMessage!.startsWith('저장 실패'),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isSaving ? null : _resetToDefault,
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: const Text('기본값 불러오기'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                          side: const BorderSide(color: AppColors.border),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const ValueKey('dongpa-config-save'),
                        onPressed: _isSaving || !_isDirty ? null : _save,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.save_outlined, size: 18),
                        label: Text(_isSaving ? '저장 중' : '저장'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          disabledBackgroundColor: AppColors.accent.withValues(
                            alpha: 0.35,
                          ),
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ConfigSummary extends StatelessWidget {
  const _ConfigSummary({required this.config});

  final DongpaConfig config;

  @override
  Widget build(BuildContext context) {
    final oneSeedAmount = config.seedSplit > 0
        ? config.initialCapital / config.seedSplit
        : 0.0;
    final defaultConfig = DongpaConfig.defaultConfig;
    final referenceDiffs = <String>[
      if (!_sameDay(config.startDate, defaultConfig.startDate))
        '시작일 ${dateDash(config.startDate)} (기본값 ${dateDash(defaultConfig.startDate)})',
      if (config.seedSplit != defaultConfig.seedSplit)
        '분할 수 ${config.seedSplit}분할 (기본값 ${defaultConfig.seedSplit}분할)',
      if ((config.initialCapital - defaultConfig.initialCapital).abs() > 0.01)
        '시작 금액 \$${_formatNumber(config.initialCapital)} (기본값 \$${_formatNumber(defaultConfig.initialCapital)})',
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.tune, color: AppColors.accent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '\$${_formatNumber(config.initialCapital)} · ${config.seedSplit}분할 · 1시드 \$${_formatNumber(oneSeedAmount)}',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${dateDash(config.startDate)} 시작 · ${config.renewalPeriod}거래일 갱신',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (referenceDiffs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('dongpa-config-reference-diff'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppColors.accent.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline,
                    color: AppColors.accent,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '비교 기준과 다른 설정으로 운용 중: ${referenceDiffs.join(' · ')}',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StartDateTradingDayWarning extends StatelessWidget {
  const _StartDateTradingDayWarning({required this.dateText});

  final String dateText;

  @override
  Widget build(BuildContext context) {
    final date = _parseDate(dateText.trim());
    if (date == null || isTradingDay(date, NyseCalendarStore.holidays)) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.45)),
        ),
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: AppColors.warning,
              size: 18,
            ),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                '시작일이 미국 장 거래일이 아닙니다. 휴장일 또는 주말이면 첫 계산 기준일이 다음 거래일로 밀릴 수 있습니다.',
                style: TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfigSectionTitle extends StatelessWidget {
  const _ConfigSectionTitle(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: const TextStyle(
        color: AppColors.accentLight,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

class _ConfigTextField extends StatelessWidget {
  const _ConfigTextField({
    Key? key,
    required this.controller,
    required this.label,
    required this.hint,
    required this.keyboardType,
    required this.validator,
  }) : _inputKey = key;

  final Key? _inputKey;
  final TextEditingController controller;
  final String label;
  final String hint;
  final TextInputType keyboardType;
  final FormFieldValidator<String> validator;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 132,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              label,
              key: ValueKey('dongpa-config-label-$label'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TextFormField(
            key: _inputKey,
            controller: controller,
            keyboardType: keyboardType,
            style: const TextStyle(fontSize: 14),
            decoration: inputDeco(hint: hint),
            validator: validator,
          ),
        ),
      ],
    );
  }
}

DateTime? _parseDate(String value) {
  final parts = value.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

DateTime? _parseOptionalDate(String value) {
  if (value.isEmpty) return null;
  return _parseDate(value);
}

double? _parseDouble(String value) => double.tryParse(value.trim());

int? _parseInt(String value) => int.tryParse(value.trim());

double? _parsePercent(String value) {
  final parsed = _parseDouble(value);
  return parsed == null ? null : parsed / 100.0;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _formatNumber(double value) {
  final fixed = value.toStringAsFixed(
    value.truncateToDouble() == value ? 0 : 4,
  );
  if (!fixed.contains('.')) return fixed;
  return fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

String _formatPercent(double value) => _formatNumber(value * 100.0);

String? _validateDate(String? value) {
  if (value == null || value.trim().isEmpty) return '날짜를 입력해 주세요';
  return _parseDate(value.trim()) == null ? 'YYYY-MM-DD 형식으로 입력해 주세요' : null;
}

String? _validateOptionalDate(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  return _parseDate(value.trim()) == null ? 'YYYY-MM-DD 형식으로 입력해 주세요' : null;
}

String? _validatePositiveDouble(String? value, String label) {
  final parsed = _parseDouble(value ?? '');
  if (parsed == null) return '$label을 입력해 주세요';
  if (parsed <= 0) return '$label은 0보다 커야 합니다';
  return null;
}

String? _validatePositiveInt(String? value, String label) {
  final parsed = _parseInt(value ?? '');
  if (parsed == null) return '$label을 입력해 주세요';
  if (parsed <= 0) return '$label은 1 이상이어야 합니다';
  return null;
}

String? _validatePercent(String? value, String label) {
  final parsed = _parseDouble(value ?? '');
  if (parsed == null) return '$label을 입력해 주세요';
  if (parsed < 0 || parsed > 100) return '$label은 0~100 사이여야 합니다';
  return null;
}

// ── 데이터 출처 카드 ──────────────────────────────────────────────────────────

class DongpaDataCard extends ConsumerStatefulWidget {
  const DongpaDataCard({super.key});

  @override
  ConsumerState<DongpaDataCard> createState() => _DongpaDataCardState();
}

class _DongpaDataCardState extends ConsumerState<DongpaDataCard> {
  final _simCutoffCtrl = TextEditingController();

  bool _isRefreshing = false;
  bool _isSavingCutoff = false;
  String? _refreshMessage;
  bool _refreshOk = true;
  String? _loadedSimCutoff;

  @override
  void dispose() {
    _simCutoffCtrl.dispose();
    super.dispose();
  }

  void _syncCutoff(DongpaPriceData priceData) {
    final cutoff = priceData.simCutoff ?? '';
    if (_loadedSimCutoff == cutoff) return;
    _loadedSimCutoff = cutoff;
    _simCutoffCtrl.text = cutoff;
  }

  Future<void> _refreshData() async {
    setState(() {
      _isRefreshing = true;
      _refreshMessage = null;
    });

    try {
      final config = await ref.read(dongpaConfigProvider.future);
      DongpaPriceData? current;
      try {
        current = await ref.read(dongpaPriceDataProvider.future);
      } catch (_) {
        current = null;
      }

      final fetcher = ref.read(dongpaMarketDataFetcherProvider);
      final refreshed = await fetcher.fetchPriceData(
        startDate: config.startDate,
        existingSimCutoff: current?.simCutoff,
      );
      await ref.read(dongpaPriceStoreProvider).save(refreshed);

      ref.invalidate(dongpaPriceDataProvider);
      ref.invalidate(dongpaStateProvider);

      if (!mounted) return;
      setState(() {
        _isRefreshing = false;
        _refreshOk = true;
        _refreshMessage = '갱신됨 — 시뮬레이션 컷오프는 보존했습니다';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRefreshing = false;
        _refreshOk = false;
        _refreshMessage = '갱신 실패: $e';
      });
    }
  }

  Future<void> _saveSimCutoff(DongpaPriceData priceData) async {
    final cutoffText = _simCutoffCtrl.text.trim();
    if (_validateDate(cutoffText) != null) {
      setState(() {
        _refreshOk = false;
        _refreshMessage = '컷오프 저장 실패: YYYY-MM-DD 형식으로 입력해 주세요';
      });
      return;
    }

    await _persistSimCutoff(priceData, simCutoff: cutoffText);
  }

  Future<void> _clearSimCutoff(DongpaPriceData priceData) async {
    _simCutoffCtrl.clear();
    await _persistSimCutoff(priceData, clearSimCutoff: true);
  }

  Future<void> _persistSimCutoff(
    DongpaPriceData priceData, {
    String? simCutoff,
    bool clearSimCutoff = false,
  }) async {
    setState(() {
      _isSavingCutoff = true;
      _refreshMessage = null;
    });

    try {
      final updated = priceData.copyWith(
        simCutoff: simCutoff,
        clearSimCutoff: clearSimCutoff,
      );
      await ref.read(dongpaPriceStoreProvider).save(updated);
      ref.invalidate(dongpaPriceDataProvider);
      ref.invalidate(dongpaStateProvider);

      if (!mounted) return;
      setState(() {
        _isSavingCutoff = false;
        _refreshOk = true;
        _refreshMessage = clearSimCutoff
            ? '시뮬레이션 컷오프를 해제했습니다'
            : '시뮬레이션 컷오프를 $simCutoff로 고정했습니다';
        _loadedSimCutoff = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSavingCutoff = false;
        _refreshOk = false;
        _refreshMessage = '컷오프 저장 실패: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final priceValue = ref.watch(dongpaPriceDataProvider);
    final state = ref
        .watch(dongpaStateProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);

    return SectionCard(
      title: '데이터',
      trailing: IconButton(
        key: const ValueKey('dongpa-data-refresh'),
        tooltip: 'Yahoo Finance 갱신',
        icon: _isRefreshing
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh, size: 20),
        color: AppColors.textSecondary,
        onPressed: _isRefreshing ? null : _refreshData,
      ),
      child: AsyncValueView<DongpaPriceData>(
        value: priceValue,
        onRetry: () => ref.invalidate(dongpaPriceDataProvider),
        loading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        data: (priceData) {
          _syncCutoff(priceData);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DataMetaRows(priceData: priceData, state: state),
              const SizedBox(height: 14),
              _SimulationCutoffControl(
                controller: _simCutoffCtrl,
                isSaving: _isSavingCutoff,
                onSave: () => _saveSimCutoff(priceData),
                onClear:
                    priceData.simCutoff == null && _simCutoffCtrl.text.isEmpty
                    ? null
                    : () => _clearSimCutoff(priceData),
              ),
              const SizedBox(height: 14),
              _SourceAvailability(priceData: priceData),
              const SizedBox(height: 14),
              DongpaDailyPriceTable(priceData: priceData),
              const SizedBox(height: 14),
              PageStorage(
                bucket: PageStorageBucket(),
                child: const DsExpandable(
                  title: '모드 판정 규칙',
                  subtitle: 'QQQ 주간 RSI-14',
                  children: [_ModeRuleBox()],
                ),
              ),
              const SizedBox(height: 14),
              _WeekModeList(weekModes: state?.weekModes ?? const []),
              if (_refreshMessage != null) ...[
                const SizedBox(height: 12),
                ResultBanner(message: _refreshMessage!, isOk: _refreshOk),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _DataMetaRows extends StatelessWidget {
  const _DataMetaRows({required this.priceData, required this.state});

  final DongpaPriceData priceData;
  final DongpaState? state;

  @override
  Widget build(BuildContext context) {
    final lastPriceDate =
        state?.lastPriceDate ??
        (priceData.prices.isEmpty ? null : priceData.prices.last.$1);
    return Column(
      children: [
        _DataRow('마지막 가격일', lastPriceDate ?? '-'),
        const SizedBox(height: 6),
        _DataRow('마지막 가져오기', _formatTimestamp(priceData.fetchedAt)),
        const SizedBox(height: 6),
        _DataRow('시뮬레이션 컷오프', priceData.simCutoff ?? '없음'),
      ],
    );
  }
}

class _DataRow extends StatelessWidget {
  const _DataRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _SimulationCutoffControl extends StatelessWidget {
  const _SimulationCutoffControl({
    required this.controller,
    required this.isSaving,
    required this.onSave,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool isSaving;
  final VoidCallback onSave;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '시뮬레이션 컷오프',
            style: TextStyle(
              color: AppColors.accentLight,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('dongpa-sim-cutoff-field'),
            controller: controller,
            keyboardType: TextInputType.datetime,
            style: const TextStyle(fontSize: 13),
            decoration: inputDeco(hint: '2026-05-15'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('dongpa-sim-cutoff-clear'),
                  onPressed: isSaving ? null : onClear,
                  icon: const Icon(Icons.backspace_outlined, size: 17),
                  label: const Text('해제'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  key: const ValueKey('dongpa-sim-cutoff-save'),
                  onPressed: isSaving ? null : onSave,
                  icon: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.lock_clock_outlined, size: 17),
                  label: Text(isSaving ? '저장 중' : '고정'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Yahoo 갱신은 이 날짜를 보존하며, 해제하면 최신 가격일까지 다시 시뮬레이션합니다.',
            style: TextStyle(
              color: AppColors.textMuted,
              fontSize: 12,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceAvailability extends StatelessWidget {
  const _SourceAvailability({required this.priceData});

  final DongpaPriceData priceData;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _SourceChip(symbol: 'SOXL', prices: priceData.prices),
        _SourceChip(
          symbol: 'TQQQ',
          prices: priceData.symbolPrices['TQQQ'] ?? const [],
        ),
        _SourceChip(symbol: 'QQQ RSI', prices: priceData.rsiPrices),
        _SourceChip(
          symbol: priceData.isStale ? '캐시 stale' : '캐시 fresh',
          prices: priceData.prices,
          forceWarning: priceData.isStale,
        ),
      ],
    );
  }
}

class _SourceChip extends StatelessWidget {
  const _SourceChip({
    required this.symbol,
    required this.prices,
    this.forceWarning = false,
  });

  final String symbol;
  final List<(String, double)> prices;
  final bool forceWarning;

  @override
  Widget build(BuildContext context) {
    final ok = prices.isNotEmpty && !forceWarning;
    final color = ok ? AppColors.statusOk : AppColors.warning;
    final value = prices.isEmpty
        ? '없음'
        : '${prices.last.$1} · ${prices.length}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        '$symbol $value',
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ModeRuleBox extends StatelessWidget {
  const _ModeRuleBox();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: const Text(
        'QQQ 주간 RSI-14 기준: RSI <= 35는 AG, RSI >= 65는 SF, 그 외 구간은 이전 모드를 유지하거나 전환 보정 규칙을 적용합니다.',
        style: TextStyle(
          color: AppColors.textSecondary,
          fontSize: 12,
          height: 1.35,
        ),
      ),
    );
  }
}

class _WeekModeList extends StatelessWidget {
  const _WeekModeList({required this.weekModes});

  final List<WeekMode> weekModes;

  @override
  Widget build(BuildContext context) {
    if (weekModes.isEmpty) {
      return const Text(
        '주간 모드 근거 없음',
        style: TextStyle(color: AppColors.textMuted, fontSize: 12),
      );
    }

    final latest = weekModes.reversed.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '주간 모드 근거',
          style: TextStyle(
            color: AppColors.accentLight,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < latest.length; i++) ...[
          _WeekModeRow(mode: latest[i]),
          if (i < latest.length - 1)
            const Divider(height: 14, color: AppColors.border),
        ],
      ],
    );
  }
}

class _WeekModeRow extends StatelessWidget {
  const _WeekModeRow({required this.mode});

  final WeekMode mode;

  @override
  Widget build(BuildContext context) {
    final isSafe = mode.mode == DongpaMode.safe;
    final label = isSafe ? 'SF' : 'AG';
    final color = isSafe ? AppColors.info : AppColors.warning;
    return Row(
      children: [
        Container(
          width: 34,
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '${dateDash(mode.start)} ~ ${dateDash(mode.end)}',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Text(
          'RSI ${_formatNullable(mode.rsi)} / 전주 ${_formatNullable(mode.previousRsi)}',
          style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
      ],
    );
  }
}

String _formatTimestamp(String? value) {
  if (value == null || value.isEmpty) return '-';
  final parsed = DateTime.tryParse(value);
  if (parsed == null) return value;
  return parsed.toLocal().toString().split('.').first;
}

String _formatNullable(double? value) =>
    value == null ? '-' : value.toStringAsFixed(1);
