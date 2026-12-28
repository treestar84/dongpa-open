import '../history/broker_verification_page.dart';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../providers/orders_provider.dart';
import '../../providers/dongpa_automation_provider.dart';
import '../../providers/daytime_pre_approval_provider.dart';
import '../../data/kiwoom/kiwoom_connection_probe.dart';
import '../../data/notifications/notification_scheduler.dart';
import '../../data/kis/kis_connection_probe.dart';
import '../../data/backup/backup_service.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/config/kis_config.dart';
import '../../domain/config/kiwoom_config.dart';
import '../../domain/config/notification_settings.dart';
import '../../domain/config/security_settings.dart';
import '../../domain/strategy/kis_self_trade_guard.dart';
import '../../providers/broker_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/kiwoom_provider.dart';
import '../../providers/macro_provider.dart';
import '../../providers/notification_provider.dart';
import '../../providers/security_provider.dart';
import '../shell/nav_state.dart';
import '../theme/colors.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';

class SettingsTab extends ConsumerStatefulWidget {
  const SettingsTab({super.key}) : _connectionOnly = false;
  const SettingsTab.connection({super.key}) : _connectionOnly = true;
  final bool _connectionOnly;

  @override
  ConsumerState<SettingsTab> createState() => _SettingsTabState();
}

enum _SettingsGroup {
  all('전체'),
  connection('계좌 연결'),
  safety('운용·안전'),
  routine('알림·백업');

  const _SettingsGroup(this.label);
  final String label;
}

class _SettingsTabState extends ConsumerState<SettingsTab> {
  _SettingsGroup _group = _SettingsGroup.all;
  final _overviewAnchor = GlobalKey();
  final _haltAnchor = GlobalKey();
  final _haltPanel = ExpansibleController();
  final _formKey = GlobalKey<FormState>();
  final _appkeyCtrl = TextEditingController();
  final _appsecretCtrl = TextEditingController();
  final _accountNoCtrl = TextEditingController();
  final _accountProductCodeCtrl = TextEditingController(text: '01');
  final _htsIdCtrl = TextEditingController();
  final _fredApiKeyCtrl = TextEditingController();

  bool _isMock = true;
  bool _obscureSecret = true;
  bool _saving = false;
  bool _testing = false;
  String? _testResult;
  bool _testOk = false;
  bool _hasStoredSecret = false;
  bool _hasStoredFredKey = false;
  bool _savingFred = false;
  List<_ConnectionStepResult> _connectionSteps = const [];
  bool _loaded = false;
  bool _connectionLoadFailed = false;

  // ── 키움 설정 ─────────────────────────────────────────────────────────────
  final _kiwoomFormKey = GlobalKey<FormState>();
  final _kiwoomAppkeyCtrl = TextEditingController();
  final _kiwoomSecretkeyCtrl = TextEditingController();
  final _kiwoomAccountNoCtrl = TextEditingController();
  bool _kiwoomIsMock = true;
  bool _kiwoomObscureSecret = true;
  bool _kiwoomSaving = false;
  bool _kiwoomTesting = false;
  String? _kiwoomTestResult;
  bool _kiwoomTestOk = false;
  bool _kiwoomHasStoredSecret = false;
  List<_ConnectionStepResult> _kiwoomConnectionSteps = const [];
  bool _kiwoomLoaded = false;

  @override
  void initState() {
    super.initState();
    for (final field in [
      _appkeyCtrl,
      _appsecretCtrl,
      _accountNoCtrl,
      _accountProductCodeCtrl,
      _htsIdCtrl,
    ]) {
      _onTextChange(field, _clearKisCheck);
    }
    for (final field in [
      _kiwoomAppkeyCtrl,
      _kiwoomSecretkeyCtrl,
      _kiwoomAccountNoCtrl,
    ]) {
      _onTextChange(field, _clearKiwoomCheck);
    }
    _loadConnections();
    if (!widget._connectionOnly) {
      _loadFredKeyStatus();
      ref.listenManual(settingsFocusProvider, (_, target) {
        if (target == null) return;
        final halt = target == SettingsFocus.halt;
        setState(() {
          _group = halt ? _SettingsGroup.safety : _SettingsGroup.connection;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || ref.read(settingsFocusProvider) != target) return;
          ref.read(settingsFocusProvider.notifier).state = null;
          if (halt) _haltPanel.expand();
          final anchor = (halt ? _haltAnchor : _overviewAnchor).currentContext;
          if (anchor != null) Scrollable.ensureVisible(anchor);
        });
      }, fireImmediately: true);
    }
  }

  void _onTextChange(TextEditingController field, VoidCallback changed) {
    var text = field.text;
    field.addListener(() {
      if (text == field.text) return;
      text = field.text;
      changed();
    });
  }

  int _kisRevision = 0, _kiwoomRevision = 0;
  KisConfig? _verifiedKis;
  KiwoomConfig? _verifiedKiwoom;

  void _clearKisCheck() {
    _kisRevision++;
    _verifiedKis = null;
    if (_testResult != null) {
      setState(() {
        _testResult = null;
        _connectionSteps = [];
      });
    }
  }

  void _clearKiwoomCheck() {
    _kiwoomRevision++;
    _verifiedKiwoom = null;
    if (_kiwoomTestResult != null) {
      setState(() {
        _kiwoomTestResult = null;
        _kiwoomConnectionSteps = [];
      });
    }
  }

  String _probeFailure(Object error) => switch (error) {
    FormatException() => '이 계좌·환경의 인증정보를 입력하세요.',
    KisAuthError() || KiwoomAuthError() => '인증 실패 · 앱 키와 비밀키를 확인하세요.',
    NetworkError() => '네트워크 연결을 확인하세요.',
    _ => '계좌와 환경, 증권사 조회 권한을 확인하세요.',
  };

  Future<bool> _confirmAccount(
    String broker,
    String current,
    String next,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: Text('$broker 연결 적용'),
          content: Text('현재 연결  $current\n적용할 연결  $next'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('이 계좌 적용'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _loadConnections() async {
    try {
      await Future.wait([
        if (!_loaded) _loadConfig(),
        if (!_kiwoomLoaded) _loadKiwoomConfig(),
      ]);
    } catch (_) {
      if (mounted) setState(() => _connectionLoadFailed = true);
    }
  }

  Future<void> _loadKiwoomConfig() async {
    final config = await ref.read(kiwoomConfigProvider.future);
    if (config != null && mounted) {
      setState(() {
        _kiwoomAppkeyCtrl.text = config.appkey;
        _kiwoomSecretkeyCtrl.clear();
        _kiwoomAccountNoCtrl.text = config.accountNo;
        _kiwoomIsMock = config.environment.trim() != 'real';
        _kiwoomHasStoredSecret = config.secretkey.isNotEmpty;
        _kiwoomLoaded = true;
      });
    } else if (mounted) {
      setState(() => _kiwoomLoaded = true);
    }
  }

  Future<void> _loadConfig() async {
    final config = await ref.read(kisConfigProvider.future);
    if (config != null && mounted) {
      setState(() {
        _appkeyCtrl.text = config.appkey;
        _appsecretCtrl.clear();
        _accountNoCtrl.text = config.accountNo;
        _accountProductCodeCtrl.text = config.accountProductCode;
        _htsIdCtrl.text = config.htsId;
        _isMock = config.environment.trim() != 'real';
        _hasStoredSecret = config.appsecret.isNotEmpty;
        _loaded = true;
      });
    } else if (mounted) {
      setState(() => _loaded = true);
    }
  }

  Future<void> _loadFredKeyStatus() async {
    try {
      final apiKey = await ref.read(configRepositoryProvider).loadFredApiKey();
      if (mounted) setState(() => _hasStoredFredKey = apiKey.isNotEmpty);
    } catch (_) {
      if (mounted) setState(() => _hasStoredFredKey = false);
    }
  }

  @override
  void dispose() {
    _haltPanel.dispose();
    _appkeyCtrl.dispose();
    _appsecretCtrl.dispose();
    _accountNoCtrl.dispose();
    _accountProductCodeCtrl.dispose();
    _htsIdCtrl.dispose();
    _fredApiKeyCtrl.dispose();
    _kiwoomAppkeyCtrl.dispose();
    _kiwoomSecretkeyCtrl.dispose();
    _kiwoomAccountNoCtrl.dispose();
    super.dispose();
  }

  KisConfig _draftConfig() => KisConfig(
    environment: _isMock ? 'mock' : 'real',
    appkey: _appkeyCtrl.text.trim(),
    appsecret: _appsecretCtrl.text.trim(),
    accountNo: _accountNoCtrl.text.trim(),
    accountProductCode: _accountProductCodeCtrl.text.trim(),
    htsId: _htsIdCtrl.text.trim(),
  );

  Future<void> _save() async {
    if (_testing || _saving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final config = _verifiedKis;
      if (config == null) throw const FormatException('unverified draft');
      final previous = await ref.read(kisConfigProvider.future);
      if (!mounted || !identical(config, _verifiedKis)) return;
      final current = previous == null
          ? '미설정'
          : '${previous.isMock ? "모의" : "실전"} · ${previous.accountMask}';
      final next = '${config.isMock ? "모의" : "실전"} · ${config.accountMask}';
      if (!await _confirmAccount('한국투자증권', current, next) ||
          !mounted ||
          !identical(config, _verifiedKis)) {
        return;
      }
      await ref.read(applyKisConfigProvider)(config);
      if (mounted) {
        _clearKisCheck();
        _appsecretCtrl.clear();
        setState(() => _hasStoredSecret = config.appsecret.isNotEmpty);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('설정이 저장되었습니다'),
            backgroundColor: AppColors.statusOk,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('계좌 설정을 저장하지 못했습니다. 보안 저장소와 입력값을 확인하세요.'),
            backgroundColor: AppColors.statusError,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testConnection() async {
    if (_testing || _saving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _testing = true;
      _testResult = null;
      _connectionSteps = const [];
    });
    final revision = _kisRevision;
    _verifiedKis = null;
    try {
      final config = await ref
          .read(configRepositoryProvider)
          .resolveDraft(_draftConfig());
      if (!config.isConfigured) throw const FormatException('credentials');
      if (!mounted || revision != _kisRevision) return;
      final probeResult = await ref.read(kisDraftProbeProvider)(config);
      if (!mounted || revision != _kisRevision) return;
      setState(() {
        _verifiedKis = config;
        _testOk = true;
        _connectionSteps = probeResult.steps.map(_mapProbeStep).toList();
        _testResult = probeResult.successMessage;
      });
    } catch (e) {
      if (!mounted || revision != _kisRevision) return;
      setState(() {
        _testOk = false;
        _testResult = '입력값 연결 검사 실패 · ${_probeFailure(e)}';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  KiwoomConfig _draftKiwoomConfig() => KiwoomConfig(
    environment: _kiwoomIsMock ? 'mock' : 'real',
    appkey: _kiwoomAppkeyCtrl.text.trim(),
    secretkey: _kiwoomSecretkeyCtrl.text.trim(),
    accountNo: _kiwoomAccountNoCtrl.text.trim(),
  );

  Future<void> _saveKiwoom() async {
    if (_kiwoomTesting || _kiwoomSaving) return;
    if (!_kiwoomFormKey.currentState!.validate()) return;
    setState(() => _kiwoomSaving = true);
    try {
      final config = _verifiedKiwoom;
      if (config == null) throw const FormatException('unverified draft');
      final previous = await ref.read(kiwoomConfigProvider.future);
      if (!mounted || !identical(config, _verifiedKiwoom)) return;
      final current = previous == null
          ? '미설정'
          : '${previous.isMock ? "모의" : "실전"} · ${previous.accountMask}';
      final next = '${config.isMock ? "모의" : "실전"} · ${config.accountMask}';
      if (!await _confirmAccount('키움증권', current, next) ||
          !mounted ||
          !identical(config, _verifiedKiwoom)) {
        return;
      }
      await ref.read(applyKiwoomConfigProvider)(config);
      if (mounted) {
        _clearKiwoomCheck();
        _kiwoomSecretkeyCtrl.clear();
        setState(() => _kiwoomHasStoredSecret = config.secretkey.isNotEmpty);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('키움 설정이 저장되었습니다'),
            backgroundColor: AppColors.statusOk,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('계좌 설정을 저장하지 못했습니다. 보안 저장소와 입력값을 확인하세요.'),
            backgroundColor: AppColors.statusError,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _kiwoomSaving = false);
    }
  }

  Future<void> _testKiwoomConnection() async {
    if (_kiwoomTesting || _kiwoomSaving) return;
    if (!_kiwoomFormKey.currentState!.validate()) return;
    setState(() {
      _kiwoomTesting = true;
      _kiwoomTestResult = null;
      _kiwoomConnectionSteps = const [];
    });
    final revision = _kiwoomRevision;
    _verifiedKiwoom = null;
    try {
      final config = await ref
          .read(kiwoomConfigRepositoryProvider)
          .resolveDraft(_draftKiwoomConfig());
      if (!config.isConfigured) throw const FormatException('credentials');
      if (!mounted || revision != _kiwoomRevision) return;
      final probeResult = await ref.read(kiwoomDraftProbeProvider)(config);
      if (!mounted || revision != _kiwoomRevision) return;
      setState(() {
        _verifiedKiwoom = config;
        _kiwoomTestOk = true;
        _kiwoomConnectionSteps = probeResult.steps
            .map(_mapKiwoomProbeStep)
            .toList();
        _kiwoomTestResult = probeResult.successMessage;
      });
    } catch (e) {
      if (!mounted || revision != _kiwoomRevision) return;
      setState(() {
        _kiwoomTestOk = false;
        _kiwoomTestResult = '입력값 연결 검사 실패 · ${_probeFailure(e)}';
      });
    } finally {
      if (mounted) setState(() => _kiwoomTesting = false);
    }
  }

  _ConnectionStepResult _mapKiwoomProbeStep(KiwoomProbeStep step) =>
      _ConnectionStepResult(
        label: step.label,
        detail: step.detail,
        status: switch (step.status) {
          KiwoomProbeStepStatus.pass => _ConnectionStepStatus.pass,
          KiwoomProbeStepStatus.skipped => _ConnectionStepStatus.skipped,
        },
      );

  Future<void> _deleteFredApiKey() async {
    if (_savingFred || !_hasStoredFredKey) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('기기에 저장한 FRED 키를 삭제할까요?'),
        content: const Text(
          '이 기기에서 키를 지웁니다. 키를 다시 등록할 때까지 FRED 지표를 조회하지 못할 수 있습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          TextButton(
            key: const ValueKey('fred-confirm-delete'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _updateFredApiKey(delete: true);
  }

  Future<void> _updateFredApiKey({bool delete = false}) async {
    final value = _fredApiKeyCtrl.text.trim();
    if (_savingFred || (!delete && value.isEmpty)) return;
    final repository = ref.read(configRepositoryProvider);
    setState(() => _savingFred = true);
    try {
      if (delete) {
        await repository.deleteFredApiKey();
      } else {
        await repository.saveFredApiKey(value);
      }
      if (!mounted) return;
      _fredApiKeyCtrl.clear();
      setState(() => _hasStoredFredKey = !delete);
      ref.invalidate(fredConfigProvider);
      ref.invalidate(fredApiRepositoryProvider);
      ref.invalidate(macroDashboardProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            delete ? '기기에 저장한 FRED 키를 삭제했습니다.' : 'FRED API 키가 저장되었습니다',
          ),
          backgroundColor: AppColors.statusOk,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('FRED 키를 변경하지 못했습니다. 기기의 보안 저장소를 확인하세요.'),
          backgroundColor: AppColors.statusError,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _savingFred = false);
    }
  }

  _ConnectionStepResult _mapProbeStep(KisProbeStep step) =>
      _ConnectionStepResult(
        label: step.label,
        detail: step.detail,
        status: switch (step.status) {
          KisProbeStepStatus.pass => _ConnectionStepStatus.pass,
          KisProbeStepStatus.skipped => _ConnectionStepStatus.skipped,
        },
      );

  Widget _connectionLoadNotice({BrokerId? only}) {
    final pending = [
      if (!_loaded && only != BrokerId.kiwoom) '한국투자증권',
      if (!_kiwoomLoaded && only != BrokerId.kis) '키움증권',
    ].join(' · ');
    if (pending.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _connectionLoadFailed
                ? '$pending 연결 설정을 읽지 못했습니다.'
                : '$pending 연결 설정 조회 중…',
          ),
          if (_connectionLoadFailed)
            TextButton.icon(
              icon: const Icon(Icons.refresh),
              label: const Text('설정 다시 읽기'),
              onPressed: () {
                setState(() => _connectionLoadFailed = false);
                if (!_loaded) ref.invalidate(kisConfigProvider);
                if (!_kiwoomLoaded) ref.invalidate(kiwoomConfigProvider);
                _loadConnections();
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(confirmedBrokerProvider);
    final activeBroker = selected.isLoading ? null : selected.asData?.value;
    final saved = ref.watch(activeBrokerConfigStatusProvider);
    final isKis = activeBroker == BrokerId.kis;
    Widget group(_SettingsGroup group, List<Widget> children) => Visibility(
      visible: _group == _SettingsGroup.all || _group == group,
      maintainState: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SettingsOverviewCard(
            key: _overviewAnchor,
            broker: activeBroker,
            saved: saved,
            lastTest: activeBroker == null
                ? null
                : isKis
                ? _testResult
                : _kiwoomTestResult,
            testOk: isKis ? _testOk : _kiwoomTestOk,
          ),
          if (!widget._connectionOnly)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final group in _SettingsGroup.values)
                    ChoiceChip(
                      label: Text(group.label),
                      selected: _group == group,
                      onSelected: (_) {
                        FocusManager.instance.primaryFocus?.unfocus();
                        setState(() => _group = group);
                      },
                    ),
                ],
              ),
            ),
          group(_SettingsGroup.connection, [
            if (!widget._connectionOnly || activeBroker != null)
              _connectionLoadNotice(
                only: widget._connectionOnly ? activeBroker : null,
              ),
            if (widget._connectionOnly && activeBroker == null)
              Text(
                selected.hasError
                    ? '오른쪽 위에서 사용할 증권사를 선택하세요.'
                    : '저장한 증권사를 확인하고 있습니다.',
              ),
            if (!widget._connectionOnly)
              OutlinedButton.icon(
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('주문 없는 조회 검증 · 운용 로그'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const BrokerVerificationPage(),
                  ),
                ),
              ),
            if (_loaded && (!widget._connectionOnly || isKis))
              Form(
                key: _formKey,
                child: _SettingsPanel(
                  title: '연결 (KIS)',
                  subtitle: _isMock ? '모의투자 계좌와 KIS API' : '실전투자 계좌와 KIS API',
                  icon: Icons.key_outlined,
                  initiallyExpanded: true,
                  status: StatusChip(
                    label: _isMock ? '모의투자' : '실전투자',
                    status: _isMock ? ChipStatus.neutral : ChipStatus.warn,
                  ),
                  trailing: activeBroker == BrokerId.kis
                      ? const StatusChip(
                          label: '선택 증권사',
                          status: ChipStatus.info,
                        )
                      : null,
                  child: Column(
                    children: [
                      _KisApiSection(
                        appkeyCtrl: _appkeyCtrl,
                        appsecretCtrl: _appsecretCtrl,
                        hasStoredSecret: _hasStoredSecret,
                        obscureSecret: _obscureSecret,
                        onToggleObscure: () =>
                            setState(() => _obscureSecret = !_obscureSecret),
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1, color: AppColors.border),
                      const SizedBox(height: 14),
                      _AccountSection(
                        accountNoCtrl: _accountNoCtrl,
                        accountProductCodeCtrl: _accountProductCodeCtrl,
                        htsIdCtrl: _htsIdCtrl,
                        isMock: _isMock,
                        onEnvChanged: (v) => setState(() {
                          _clearKisCheck();
                          _isMock = v;
                          _testResult = null;
                          _connectionSteps = const [];
                        }),
                      ),
                      if (_testResult != null) ...[
                        _TestResultBanner(message: _testResult!, isOk: _testOk),
                      ],
                      if (_connectionSteps.isNotEmpty) ...[
                        _ConnectionChecklist(steps: _connectionSteps),
                      ],
                      const SizedBox(height: 6),
                      _ActionButtons(
                        saving: _saving,
                        testing: _testing,
                        onSave: _verifiedKis == null ? null : _save,
                        onTest: _testConnection,
                      ),
                    ],
                  ),
                ),
              ),
            if (_kiwoomLoaded &&
                (!widget._connectionOnly || activeBroker == BrokerId.kiwoom))
              _KiwoomPanel(
                formKey: _kiwoomFormKey,
                isMock: _kiwoomIsMock,
                active: activeBroker == BrokerId.kiwoom,
                appkeyCtrl: _kiwoomAppkeyCtrl,
                secretkeyCtrl: _kiwoomSecretkeyCtrl,
                accountNoCtrl: _kiwoomAccountNoCtrl,
                hasStoredSecret: _kiwoomHasStoredSecret,
                obscureSecret: _kiwoomObscureSecret,
                onToggleObscure: () => setState(
                  () => _kiwoomObscureSecret = !_kiwoomObscureSecret,
                ),
                onEnvChanged: (v) => setState(() {
                  _clearKiwoomCheck();
                  _kiwoomIsMock = v;
                  _kiwoomTestResult = null;
                  _kiwoomConnectionSteps = const [];
                }),
                saving: _kiwoomSaving,
                testing: _kiwoomTesting,
                onSave: _verifiedKiwoom == null ? null : _saveKiwoom,
                onTest: _testKiwoomConnection,
                testResult: _kiwoomTestResult,
                testOk: _kiwoomTestOk,
                connectionSteps: _kiwoomConnectionSteps,
              ),
            if (!widget._connectionOnly)
              _FredApiSection(
                apiKeyCtrl: _fredApiKeyCtrl,
                hasStoredKey: _hasStoredFredKey,
                saving: _savingFred,
                onSave: _updateFredApiKey,
                onDelete: _deleteFredApiKey,
              ),
          ]),
          if (!widget._connectionOnly)
            group(_SettingsGroup.safety, [
              const _DongpaOperationSection(),
              const _SecuritySettingsSection(),
              const _SelfTradeGuardSection(),
              _OrderKillSwitchSection(key: _haltAnchor, controller: _haltPanel),
            ]),
          if (!widget._connectionOnly)
            group(_SettingsGroup.routine, [
              const NotificationSettingsSection(),
              const BackupSection(),
            ]),
        ],
      ),
    );
  }
}

class _SettingsOverviewCard extends StatelessWidget {
  const _SettingsOverviewCard({
    super.key,
    required this.broker,
    required this.saved,
    required this.lastTest,
    required this.testOk,
  });
  final BrokerId? broker;
  final AsyncValue<BrokerConfigStatus> saved;
  final String? lastTest;
  final bool testOk;
  @override
  Widget build(BuildContext context) {
    final status = saved.isLoading ? null : saved.asData?.value;
    final label = status == null || status.brokerId != broker
        ? saved.hasError
              ? '설정 조회 실패'
              : '설정 확인 중'
        : !status.isConfigured
        ? '연결할 계좌 미설정'
        : '${status.isMock ? '모의투자' : '실전투자'} · ${status.accountMask ?? '계좌 미확인'}';
    return SectionCard(
      title: '설정 요약',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            broker?.displayName ?? (saved.hasError ? '증권사 확인 필요' : '증권사 확인 중…'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(
                label: label,
                status: status?.environment == 'real'
                    ? ChipStatus.warn
                    : ChipStatus.neutral,
              ),
              Text(
                '입력값 연결 검사 · ${lastTest == null
                    ? '미검증'
                    : testOk
                    ? '정상'
                    : '실패'}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.child,
    this.initiallyExpanded = false,
    this.controller,
    this.status,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Widget child;
  final bool initiallyExpanded;
  final ExpansibleController? controller;
  final Widget? status;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Material(
        color: AppColors.cardBackground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            controller: controller,
            initiallyExpanded: initiallyExpanded,
            maintainState: true,
            tilePadding: const EdgeInsets.fromLTRB(14, 6, 12, 6),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            iconColor: AppColors.textSecondary,
            collapsedIconColor: AppColors.textMuted,
            leading: Icon(icon, size: 20, color: AppColors.accentLight),
            title: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                ?status,
                ?trailing,
              ],
            ),
            subtitle: Text(
              subtitle,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
            children: [child],
          ),
        ),
      ),
    );
  }
}

class _InlineSectionHeader extends StatelessWidget {
  const _InlineSectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        title,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

// ── KIS API 키 섹션 ───────────────────────────────────────────────────────────

class _KisApiSection extends StatelessWidget {
  const _KisApiSection({
    required this.appkeyCtrl,
    required this.appsecretCtrl,
    required this.hasStoredSecret,
    required this.obscureSecret,
    required this.onToggleObscure,
  });

  final TextEditingController appkeyCtrl;
  final TextEditingController appsecretCtrl;
  final bool hasStoredSecret;
  final bool obscureSecret;
  final VoidCallback onToggleObscure;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const _InlineSectionHeader('KIS API 키'),
        const SizedBox(height: 10),
        _SettingsField(
          controller: appkeyCtrl,
          obscureText: true,
          label: 'App Key',
          hint: 'PS2...',
          validator: (v) =>
              (v == null || v.trim().isEmpty) ? 'App Key를 입력해 주세요' : null,
        ),
        const SizedBox(height: 10),
        _SettingsField(
          controller: appsecretCtrl,
          label: 'App Secret',
          hint: hasStoredSecret ? '저장됨 · 변경할 때만 입력' : '••••••••',
          obscureText: obscureSecret,
          suffixIcon: IconButton(
            tooltip: obscureSecret ? '입력한 비밀 키 보기' : '비밀 키 가리기',
            icon: Icon(
              obscureSecret
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              color: AppColors.textMuted,
              size: 20,
            ),
            onPressed: onToggleObscure,
          ),
          validator: (v) => (v == null || v.trim().isEmpty) && !hasStoredSecret
              ? 'App Secret을 입력해 주세요'
              : null,
        ),
      ],
    );
  }
}

// ── 키움 API 키 섹션 ──────────────────────────────────────────────────────────

class _KiwoomPanel extends StatelessWidget {
  const _KiwoomPanel({
    required this.formKey,
    required this.isMock,
    required this.active,
    required this.appkeyCtrl,
    required this.secretkeyCtrl,
    required this.accountNoCtrl,
    required this.hasStoredSecret,
    required this.obscureSecret,
    required this.onToggleObscure,
    required this.onEnvChanged,
    required this.saving,
    required this.testing,
    required this.onSave,
    required this.onTest,
    required this.testResult,
    required this.testOk,
    required this.connectionSteps,
  });

  final GlobalKey<FormState> formKey;
  final bool isMock;
  final bool active;
  final TextEditingController appkeyCtrl;
  final TextEditingController secretkeyCtrl;
  final TextEditingController accountNoCtrl;
  final bool hasStoredSecret;
  final bool obscureSecret;
  final VoidCallback onToggleObscure;
  final ValueChanged<bool> onEnvChanged;
  final bool saving;
  final bool testing;
  final VoidCallback? onSave;
  final VoidCallback onTest;
  final String? testResult;
  final bool testOk;
  final List<_ConnectionStepResult> connectionSteps;

  @override
  Widget build(BuildContext context) {
    return _SettingsPanel(
      title: '연결 (키움)',
      subtitle: isMock ? '모의투자 계좌와 키움 REST API' : '실전투자 계좌와 키움 REST API',
      icon: Icons.key_outlined,
      status: StatusChip(
        label: isMock ? '모의투자' : '실전투자',
        status: isMock ? ChipStatus.neutral : ChipStatus.warn,
      ),
      trailing: active
          ? const StatusChip(label: '선택 증권사', status: ChipStatus.info)
          : null,
      child: Form(
        key: formKey,
        child: Column(
          children: [
            const _KiwoomNotice(),
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 14),
            _KiwoomApiSection(
              appkeyCtrl: appkeyCtrl,
              secretkeyCtrl: secretkeyCtrl,
              hasStoredSecret: hasStoredSecret,
              obscureSecret: obscureSecret,
              onToggleObscure: onToggleObscure,
            ),
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 14),
            const _InlineSectionHeader('계좌 정보'),
            const SizedBox(height: 10),
            _SettingsField(
              key: const ValueKey('kiwoom-account-no-field'),
              controller: accountNoCtrl,
              obscureText: true,
              label: '계좌번호',
              hint: '12345678',
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? '계좌번호를 입력해 주세요' : null,
            ),
            const SizedBox(height: 14),
            _EnvToggle(isMock: isMock, onChanged: onEnvChanged),
            const SizedBox(height: 14),
            if (testResult != null) ...[
              _TestResultBanner(message: testResult!, isOk: testOk),
              const SizedBox(height: 12),
            ],
            if (connectionSteps.isNotEmpty) ...[
              _ConnectionChecklist(steps: connectionSteps, title: '키움 연결 검증'),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('kiwoom-test-connection'),
                    onPressed: testing || saving ? null : onTest,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.accent,
                      side: const BorderSide(color: AppColors.accent),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: const RoundedRectangleBorder(),
                    ),
                    child: testing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accent,
                            ),
                          )
                        : const Text('입력값 연결 검사'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    key: const ValueKey('kiwoom-save'),
                    onPressed: testing || saving ? null : onSave,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: AppColors.background,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: const RoundedRectangleBorder(),
                    ),
                    child: saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('검사한 계좌 적용'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _KiwoomNotice extends StatelessWidget {
  const _KiwoomNotice();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: AppColors.warning),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '키움 미국주식 REST API는 2026-07 신규 서비스로, 주문 스펙 검증 전까지 '
              '실전 주문이 차단됩니다. 모의투자로 먼저 연결을 검증하세요.',
              style: TextStyle(
                color: AppColors.warning,
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KiwoomApiSection extends StatelessWidget {
  const _KiwoomApiSection({
    required this.appkeyCtrl,
    required this.secretkeyCtrl,
    required this.hasStoredSecret,
    required this.obscureSecret,
    required this.onToggleObscure,
  });

  final TextEditingController appkeyCtrl;
  final TextEditingController secretkeyCtrl;
  final bool hasStoredSecret;
  final bool obscureSecret;
  final VoidCallback onToggleObscure;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const _InlineSectionHeader('키움 API 키'),
        const SizedBox(height: 10),
        _SettingsField(
          key: const ValueKey('kiwoom-appkey-field'),
          controller: appkeyCtrl,
          obscureText: true,
          label: 'App Key',
          hint: 'appkey...',
          validator: (v) =>
              (v == null || v.trim().isEmpty) ? 'App Key를 입력해 주세요' : null,
        ),
        const SizedBox(height: 10),
        _SettingsField(
          key: const ValueKey('kiwoom-secretkey-field'),
          controller: secretkeyCtrl,
          label: 'Secret Key',
          hint: hasStoredSecret ? '저장됨 · 변경할 때만 입력' : '••••••••',
          obscureText: obscureSecret,
          suffixIcon: IconButton(
            tooltip: obscureSecret ? '입력한 비밀 키 보기' : '비밀 키 가리기',
            icon: Icon(
              obscureSecret
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              color: AppColors.textMuted,
              size: 20,
            ),
            onPressed: onToggleObscure,
          ),
          validator: (v) => (v == null || v.trim().isEmpty) && !hasStoredSecret
              ? 'Secret Key를 입력해 주세요'
              : null,
        ),
      ],
    );
  }
}

// ── FRED API 키 섹션 ──────────────────────────────────────────────────────────

class _FredApiSection extends StatelessWidget {
  const _FredApiSection({
    required this.apiKeyCtrl,
    required this.hasStoredKey,
    required this.saving,
    required this.onSave,
    required this.onDelete,
  });

  final VoidCallback onDelete;
  final TextEditingController apiKeyCtrl;
  final bool hasStoredKey;
  final bool saving;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return _SettingsPanel(
      title: 'FRED API',
      subtitle: hasStoredKey ? '거시 데이터 키 저장됨' : '거시 데이터 키 필요',
      icon: Icons.public_outlined,
      status: StatusChip(
        label: hasStoredKey ? '저장됨' : '필요',
        status: hasStoredKey ? ChipStatus.ok : ChipStatus.warn,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _InlineSectionHeader('FRED API 키'),
          const SizedBox(height: 10),
          _SettingsField(
            key: const ValueKey('fred-api-key-field'),
            controller: apiKeyCtrl,
            label: 'API Key',
            hint: hasStoredKey ? '저장됨 · 변경할 때만 입력' : '32자 API Key',
            obscureText: true,
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: apiKeyCtrl,
            builder: (context, value, _) => ElevatedButton.icon(
              key: const ValueKey('fred-api-key-save'),
              onPressed: saving || value.text.trim().isEmpty ? null : onSave,
              icon: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined, size: 18),
              label: Text(saving ? '처리 중' : 'FRED API 키 저장'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accentLight,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: const RoundedRectangleBorder(),
              ),
            ),
          ),
          if (hasStoredKey)
            TextButton.icon(
              key: const ValueKey('fred-api-key-delete'),
              onPressed: saving ? null : onDelete,
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('기기에 저장한 키 삭제'),
            ),
        ],
      ),
    );
  }
}

// ── 계좌 설정 섹션 ────────────────────────────────────────────────────────────

class _AccountSection extends StatelessWidget {
  const _AccountSection({
    required this.accountNoCtrl,
    required this.accountProductCodeCtrl,
    required this.htsIdCtrl,
    required this.isMock,
    required this.onEnvChanged,
  });

  final TextEditingController accountNoCtrl;
  final TextEditingController accountProductCodeCtrl;
  final TextEditingController htsIdCtrl;
  final bool isMock;
  final ValueChanged<bool> onEnvChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const _InlineSectionHeader('계좌 정보'),
        const SizedBox(height: 10),
        _SettingsField(
          controller: accountNoCtrl,
          obscureText: true,
          label: '계좌번호 앞 8자리',
          hint: '12345678',
          keyboardType: TextInputType.number,
          validator: (v) {
            final value = v?.trim() ?? '';
            if (value.isEmpty) return '계좌번호 앞 8자리를 입력해 주세요';
            if (!RegExp(r'^\d{8}$').hasMatch(value)) {
              return '숫자 8자리로 입력해 주세요';
            }
            return null;
          },
        ),
        const SizedBox(height: 10),
        _SettingsField(
          controller: accountProductCodeCtrl,
          label: '계좌 상품코드 뒤 2자리',
          hint: '01',
          keyboardType: TextInputType.number,
          validator: (v) {
            final value = v?.trim() ?? '';
            if (value.isEmpty) return '상품코드 뒤 2자리를 입력해 주세요';
            if (!RegExp(r'^\d{2}$').hasMatch(value)) {
              return '숫자 2자리로 입력해 주세요';
            }
            return null;
          },
        ),
        const SizedBox(height: 10),
        _SettingsField(
          controller: htsIdCtrl,
          obscureText: true,
          label: 'HTS ID',
          hint: 'KIS Developers 고객 ID',
        ),
        const SizedBox(height: 14),
        _EnvToggle(isMock: isMock, onChanged: onEnvChanged),
      ],
    );
  }
}

class _EnvToggle extends StatelessWidget {
  const _EnvToggle({required this.isMock, required this.onChanged});

  final bool isMock;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '투자 환경',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 4),
              StatusChip(
                label: isMock ? '모의투자' : '실전투자',
                status: isMock ? ChipStatus.neutral : ChipStatus.warn,
              ),
            ],
          ),
        ),
        Switch(
          value: !isMock,
          activeThumbColor: AppColors.statusOk,
          inactiveTrackColor: AppColors.warning.withValues(alpha: 0.4),
          onChanged: (v) => onChanged(!v),
        ),
      ],
    );
  }
}

// ── 동파 운용 바로가기 안내 ───────────────────────────────────────────────────

class _DongpaOperationSection extends StatelessWidget {
  const _DongpaOperationSection();

  @override
  Widget build(BuildContext context) {
    return _SettingsPanel(
      title: '동파 운용 바로가기',
      subtitle: '운용 탭에서 설정 편집',
      icon: Icons.tune_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OpenOperationsButton(onPressed: () => context.go('/operations')),
        ],
      ),
    );
  }
}

class _OpenOperationsButton extends StatelessWidget {
  const _OpenOperationsButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      key: const ValueKey('open-dongpa-settings-from-settings'),
      onPressed: onPressed,
      icon: const Icon(Icons.settings_suggest_outlined, size: 18),
      label: const Text('전략에서 동파법 설정 열기'),
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.accentLight,
        side: const BorderSide(color: AppColors.accent),
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
    );
  }
}

// ── 보안 (화면 보호·앱 잠금) ──────────────────────────────────────────────────

class _SecuritySettingsSection extends ConsumerWidget {
  const _SecuritySettingsSection();

  Future<void> _changeAppLock(
    BuildContext context,
    WidgetRef ref,
    SecuritySettings settings,
    bool enabled,
  ) async {
    final authenticated = await ref
        .read(appLockServiceProvider)
        .authenticate(reason: '앱 잠금 설정을 변경하려면 기기 인증이 필요합니다');
    if (!context.mounted) return;
    if (!authenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('기기 PIN 또는 생체인증을 확인하세요. 잠금 설정은 변경되지 않았습니다.'),
        ),
      );
      return;
    }
    await _update(ref, settings.copyWith(appLockEnabled: enabled));
  }

  Future<void> _update(WidgetRef ref, SecuritySettings next) async {
    await ref.read(securitySettingsRepositoryProvider).save(next);
    ref.invalidate(securitySettingsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsValue = ref.watch(securitySettingsProvider);
    final settings = settingsValue.valueOrNull ?? SecuritySettings.defaults;
    return _SettingsPanel(
      title: '보안',
      subtitle: settings.appLockEnabled ? '앱 잠금 사용 중' : '앱 잠금 꺼짐',
      icon: Icons.lock_outline,
      child: settingsValue.isLoading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  key: const ValueKey('security-screen-protection'),
                  contentPadding: EdgeInsets.zero,
                  value: settings.screenProtectionEnabled,
                  activeThumbColor: AppColors.accent,
                  title: const Text(
                    '화면 보호',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    '스크린샷·최근 앱 미리보기 차단 (Android)',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  ),
                  onChanged: (v) => _update(
                    ref,
                    settings.copyWith(screenProtectionEnabled: v),
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey('security-app-lock'),
                  contentPadding: EdgeInsets.zero,
                  value: settings.appLockEnabled,
                  activeThumbColor: AppColors.accent,
                  title: const Text(
                    '앱 잠금(생체인증)',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    '앱 시작과 백그라운드 장시간 복귀 시 인증 요구',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  ),
                  onChanged: (v) => _changeAppLock(context, ref, settings, v),
                ),
              ],
            ),
    );
  }
}

// ── 자전가드 (KIS 당일 반대방향 차단 대응, ADR-0008) ──────────────────────────

class _SelfTradeGuardSection extends ConsumerWidget {
  const _SelfTradeGuardSection();

  Future<void> _update(WidgetRef ref, KisSelfTradeGuardSettings next) async {
    await ref.read(strategySettingsStoreProvider).saveKisSelfTradeGuard(next);
    ref.invalidate(kisSelfTradeGuardProvider);
    ref.invalidate(dongpaStateProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsValue = ref.watch(kisSelfTradeGuardProvider);
    final settings =
        settingsValue.valueOrNull ?? KisSelfTradeGuardSettings.defaults;
    return _SettingsPanel(
      title: '자전가드',
      subtitle: settings.enabled ? '사용 중' : '꺼짐',
      icon: Icons.swap_horiz_outlined,
      child: settingsValue.isLoading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  key: const ValueKey('self-trade-guard-enabled'),
                  contentPadding: EdgeInsets.zero,
                  value: settings.enabled,
                  activeThumbColor: AppColors.accent,
                  title: const Text(
                    '자전가드',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'KIS 당일 동일 종목 반대방향 차단 대응',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  ),
                  onChanged: (v) => _update(ref, settings.copyWith(enabled: v)),
                ),
                SwitchListTile(
                  key: const ValueKey('self-trade-guard-conflict-resolution'),
                  contentPadding: EdgeInsets.zero,
                  value: settings.conflictResolutionEnabled,
                  activeThumbColor: AppColors.accent,
                  title: const Text(
                    '자전해소',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    '충돌 시 매도 제출, 매수는 당일 제외',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  ),
                  onChanged: settings.enabled
                      ? (v) => _update(
                          ref,
                          settings.copyWith(conflictResolutionEnabled: v),
                        )
                      : null,
                ),
                SwitchListTile(
                  key: const ValueKey('self-trade-guard-far-target-preview'),
                  contentPadding: EdgeInsets.zero,
                  value: settings.smartTargetFilterActive,
                  activeThumbColor: AppColors.accent,
                  title: const Text(
                    '원거리 목표가 비교',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '모든 매도 목표가가 종가보다 ${(settings.unreachableTargetGapPct * 100).toStringAsFixed(0)}% 넘게 높으면 유예 시나리오를 표시합니다. 실제 주문은 매도 우선입니다.',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  onChanged: settings.conflictResolutionActive
                      ? (value) => _update(
                          ref,
                          settings.copyWith(smartTargetFilterEnabled: value),
                        )
                      : null,
                ),
                SwitchListTile(
                  key: const ValueKey('self-trade-guard-auto-apply'),
                  contentPadding: EdgeInsets.zero,
                  value: settings.autoApplyEnabled,
                  activeThumbColor: AppColors.accent,
                  title: const Text(
                    '무승인 자동적용',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    '해소·기록을 확인 없이 적용. 실주문 승인은 그대로',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  ),
                  onChanged: settings.enabled
                      ? (v) =>
                            _update(ref, settings.copyWith(autoApplyEnabled: v))
                      : null,
                ),
                SwitchListTile(
                  key: const ValueKey('self-trade-guard-missed-action'),
                  contentPadding: EdgeInsets.zero,
                  value: settings.missedActionAdjustEnabled,
                  activeThumbColor: AppColors.accent,
                  title: const Text(
                    '누락보정',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    '집행예외를 원장 재계산에 반영',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 11),
                  ),
                  onChanged: settings.enabled
                      ? (v) => _update(
                          ref,
                          settings.copyWith(missedActionAdjustEnabled: v),
                        )
                      : null,
                ),
              ],
            ),
    );
  }
}

// ── 킬 스위치 (모든 주문 정지) ────────────────────────────────────────────────

/// 킬 스위치: 1탭으로 모든 전략을 preview_only로 강등한다.
/// 강등 후 재개는 운용 탭에서 개별 모드를 다시 올려야 한다(안전 방향 단방향).
class _OrderKillSwitchSection extends ConsumerWidget {
  const _OrderKillSwitchSection({super.key, required this.controller});
  final ExpansibleController controller;

  Future<void> _haltAll(WidgetRef ref) async {
    final store = ref.read(strategySettingsStoreProvider);
    final states = await store.loadRunStates();
    final halted = states.map((s) => s.copyWith(mode: 'preview_only')).toList();
    await store.saveRunStates(halted);
    ref.invalidate(strategyRunStatesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runStatesValue = ref.watch(strategyRunStatesProvider);
    final states = runStatesValue.asData?.value;
    final activeCount = states?.where((s) => s.mode != 'preview_only').length;
    final allHalted = activeCount == 0;
    final halt = ref.watch(haltTrippedProvider);
    final haltLabel = halt.isLoading
        ? '차단 상태 조회 중'
        : switch (halt) {
            AsyncData(value: true) => '신규 실주문 차단',
            AsyncData(value: false) => 'HALT 해제 상태',
            AsyncError() => '차단 상태 미확인',
            _ => '차단 상태 조회 중',
          };
    return _SettingsPanel(
      controller: controller,
      title: '전략 모드·실주문 차단',
      subtitle: activeCount == null
          ? runStatesValue.hasError
                ? '전략 상태 미확인'
                : '전략 상태 조회 중'
          : allHalted
          ? '전 전략 미리보기 전용'
          : '미리보기 외 전략 $activeCount개',
      icon: Icons.pan_tool_outlined,
      status: StatusChip(
        label: haltLabel,
        status: !halt.isLoading && halt.asData?.value == false
            ? ChipStatus.neutral
            : ChipStatus.warn,
      ),
      child: Column(
        children: [
          SwitchListTile(
            key: const ValueKey('kill-switch-halt-all'),
            contentPadding: EdgeInsets.zero,
            value: allHalted,
            activeThumbColor: AppColors.accent,
            title: const Text(
              '모든 전략을 미리보기로 전환',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: const Text(
              '전 전략을 미리보기 전용으로 강등. 재개는 운용 탭에서.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 11),
            ),
            // 이미 전부 정지된 상태면 끌 대상이 없다(단방향 안전장치).
            onChanged: activeCount == null || allHalted
                ? null
                : (_) => _haltAll(ref),
          ),
          const _HaltSentinelTile(),
        ],
      ),
    );
  }
}

/// HALT 파일 센티널 토글. 위 스위치(전략 모드 강등)와 달리 앱 상태를 거치지
/// 않는다 — 제출 시점마다 파일 존재를 직접 확인하는 최종 차단층이다.
class _HaltSentinelTile extends ConsumerStatefulWidget {
  const _HaltSentinelTile();
  @override
  ConsumerState<_HaltSentinelTile> createState() => _HaltSentinelTileState();
}

class _HaltSentinelTileState extends ConsumerState<_HaltSentinelTile> {
  bool _busy = false;
  Future<void> _toggle(bool trip) async {
    if (_busy) return;
    setState(() => _busy = true);
    final halt = ref.read(haltSwitchProvider);
    try {
      if (trip) {
        ref.read(dongpaAutomationProvider.notifier).stop();
        await halt.trip('설정 화면에서 수동 차단');
      } else {
        final review = await halt.review();
        if (!mounted) return;
        final scope = ref.read(orderAccountScopeProvider).asData?.value?.key;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => Consumer(
            builder: (_, ref, _) {
              final selected = ref.watch(orderAccountScopeProvider);
              final matches =
                  !selected.isLoading &&
                  selected.asData?.value?.key == scope &&
                  scope != null;
              final observation = ref.watch(brokerObservationProvider);
              final observed = matches && !observation.isLoading
                  ? observation.asData?.value?.observedAt
                  : null;
              final orders = ref.watch(trackedOrdersProvider);
              final count = matches && !orders.isLoading
                  ? orders.asData?.value.where((o) => o.awaitingReceipt).length
                  : null;
              return AlertDialog(
                scrollable: true,
                title: const Text('신규 주문 차단 해제'),
                content: Text(
                  '차단 사유 · ${review.reason ?? "확인 필요"}\n마지막 계좌 대사 · ${observed == null ? "미확인" : localMinuteStamp(observed)}\n접수 미확인 주문 · ${count == null ? "조회 필요" : "$count건"}\n해제 후에도 자동 주문은 정지합니다. 가동하려면 다시 승인하세요.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('차단 유지'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('확인 후 해제'),
                  ),
                ],
              );
            },
          ),
        );
        if (!mounted || confirmed != true) return;
        if (scope != ref.read(orderAccountScopeProvider).asData?.value?.key) {
          throw StateError('계좌 변경');
        }
        ref.read(dongpaAutomationProvider.notifier).stop();
        await halt.clearReviewed(review);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('차단 상태가 바뀌었거나 변경에 실패했습니다. 상태를 다시 확인하세요.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        ref.invalidate(haltTrippedProvider);
        ref.invalidate(haltReasonProvider);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(haltTrippedProvider);
    final tripped = state.isLoading || state.hasError
        ? null
        : state.asData?.value;
    if (tripped == null) {
      return ListTile(
        title: Text(state.hasError ? '신규 실주문 차단 상태 미확인' : '차단 상태 조회 중'),
        trailing: IconButton(
          tooltip: '차단 상태 다시 조회',
          icon: const Icon(Icons.refresh),
          onPressed: () => ref.invalidate(haltTrippedProvider),
        ),
      );
    }
    final reason = tripped ? ref.watch(haltReasonProvider).valueOrNull : null;
    return SwitchListTile(
      key: const ValueKey('kill-switch-halt-sentinel'),
      contentPadding: EdgeInsets.zero,
      value: tripped,
      activeThumbColor: AppColors.statusError,
      title: const Text(
        'HALT — 실주문 전량 차단',
        style: TextStyle(
          color: AppColors.textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        _busy ? '차단 상태 변경 중…' : reason ?? '신규 실주문을 차단합니다. 접수된 주문과 보유분은 유지됩니다.',
        style: TextStyle(
          color: reason != null ? AppColors.statusError : AppColors.textMuted,
          fontSize: 11,
        ),
      ),
      onChanged: _busy ? null : _toggle,
    );
  }
}

// ── 알림 설정 ─────────────────────────────────────────────────────────────────

class NotificationSettingsSection extends ConsumerStatefulWidget {
  const NotificationSettingsSection({
    super.key,
    this.initiallyExpanded = false,
  });
  final bool initiallyExpanded;

  @override
  ConsumerState<NotificationSettingsSection> createState() =>
      _NotificationSettingsSectionState();
}

class _NotificationSettingsSectionState
    extends ConsumerState<NotificationSettingsSection> {
  bool _enabled = false;
  bool _dailyOrderReminder = true;
  bool _brokerChecklistReminder = true;
  bool _accountReconciliationReminder = false;
  bool _locDeadlineReminder = false;
  bool _protectionAlert = false;
  bool _orderResolutionAlert = false;
  bool _priceStaleAlert = false;
  int _hour = 8;
  int _minute = 30;
  bool _skipWeekends = true;
  bool _dirty = false;
  bool _saving = false;
  bool _testingNotification = false;
  String? _loadedSignature;

  void _sync(NotificationSettings settings) {
    final signature = settings.toJson().toString();
    if (_dirty && _loadedSignature != null) return;
    if (_loadedSignature == signature) return;
    _enabled = settings.enabled;
    _dailyOrderReminder = settings.dailyOrderReminder;
    _brokerChecklistReminder = settings.brokerChecklistReminder;
    _accountReconciliationReminder = settings.accountReconciliationReminder;
    _locDeadlineReminder = settings.locDeadlineReminder;
    _protectionAlert = settings.protectionAlert;
    _orderResolutionAlert = settings.orderResolutionAlert;
    _priceStaleAlert = settings.priceStaleAlert;
    _hour = settings.reminderHour;
    _minute = settings.reminderMinute;
    _skipWeekends = settings.skipWeekends;
    _loadedSignature = signature;
    _dirty = false;
  }

  void _update(VoidCallback change) {
    setState(() {
      change();
      _dirty = true;
    });
  }

  NotificationSettings get _draftSettings => NotificationSettings(
    enabled: _enabled,
    dailyOrderReminder: _dailyOrderReminder,
    brokerChecklistReminder: _brokerChecklistReminder,
    accountReconciliationReminder: _accountReconciliationReminder,
    reminderHour: _hour,
    reminderMinute: _minute,
    skipWeekends: _skipWeekends,
    locDeadlineReminder: _locDeadlineReminder,
    protectionAlert: _protectionAlert,
    orderResolutionAlert: _orderResolutionAlert,
    priceStaleAlert: _priceStaleAlert,
  );

  DongpaNotificationProfile? _notificationProfile(
    NotificationSettings settings,
  ) {
    final profile = settings.enabled && settings.accountReconciliationReminder
        ? ref.read(accountAwareNotificationProfileProvider)
        : ref.read(notificationProfileProvider);
    return profile.valueOrNull;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final settings = _draftSettings;
    try {
      await ref.read(notificationSettingsRepositoryProvider).save(settings);
      final scheduler = ref.read(notificationSchedulerProvider);
      if (settings.enabled) {
        await scheduler.requestPermissions();
      }
      await scheduler.reschedule(
        settings,
        profile: _notificationProfile(settings),
      );
      ref.invalidate(notificationSettingsProvider);
      ref.invalidate(notificationPermissionStateProvider);
      if (!mounted) return;
      setState(() {
        _dirty = false;
        _saving = false;
        _loadedSignature = settings.toJson().toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('알림 설정이 저장되었습니다'),
          backgroundColor: AppColors.statusOk,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('알림 설정 저장 실패: $e'),
          backgroundColor: AppColors.statusError,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _sendTestNotification() async {
    setState(() => _testingNotification = true);
    try {
      final scheduler = ref.read(notificationSchedulerProvider);
      final permissions = await scheduler.requestPermissions();
      ref.invalidate(notificationPermissionStateProvider);
      if (!permissions.notificationsEnabled) {
        throw StateError('기기 알림 권한이 꺼져 있습니다.');
      }
      await scheduler.showTestNotification(DongpaNotificationKind.dailyOrder);
      if (!mounted) return;
      setState(() => _testingNotification = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('테스트 알림을 보냈습니다'),
          backgroundColor: AppColors.statusOk,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _testingNotification = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('테스트 알림 실패: $e'),
          backgroundColor: AppColors.statusError,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsValue = ref.watch(notificationSettingsProvider);
    final permissionState = ref.watch(notificationPermissionStateProvider);
    final notificationEnabled = settingsValue.maybeWhen(
      data: (settings) => settings.enabled,
      orElse: () => _enabled,
    );
    return _SettingsPanel(
      title: '알림 설정',
      initiallyExpanded: widget.initiallyExpanded,
      subtitle: notificationEnabled ? '운용 알림 예약 사용 중' : '운용 알림 꺼짐',
      icon: Icons.notifications_active_outlined,
      trailing: _dirty
          ? const Text(
              '미저장',
              style: TextStyle(color: AppColors.warning, fontSize: 11),
            )
          : null,
      child: settingsValue.when(
        loading: () => const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (error, _) => Text(
          '알림 설정을 불러오지 못했습니다: $error',
          style: const TextStyle(color: AppColors.statusError, fontSize: 12),
        ),
        data: (settings) {
          _sync(settings);
          final draftSettings = _draftSettings;
          final notificationProfile =
              draftSettings.enabled &&
                  draftSettings.accountReconciliationReminder
              ? ref.watch(accountAwareNotificationProfileProvider)
              : ref.watch(notificationProfileProvider);
          final profile = notificationProfile.valueOrNull;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _NotificationSwitch(
                title: '알림 사용',
                value: _enabled,
                onChanged: (value) => _update(() => _enabled = value),
              ),
              const Divider(height: 20, color: AppColors.border),
              _NotificationSwitch(
                title: '오늘 주문 알림',
                value: _dailyOrderReminder,
                enabled: _enabled,
                onChanged: (value) =>
                    _update(() => _dailyOrderReminder = value),
              ),
              _NotificationSwitch(
                title: '브로커 체크리스트 알림',
                subtitle: '예약 주문과 손절/MOC 확인 대상 알림',
                value: _brokerChecklistReminder,
                enabled: _enabled,
                onChanged: (value) =>
                    _update(() => _brokerChecklistReminder = value),
              ),
              _NotificationSwitch(
                title: '계좌 대사 알림',
                subtitle: 'KIS 스냅샷과 동파 상태 차이 확인 알림',
                value: _accountReconciliationReminder,
                enabled: _enabled,
                onChanged: (value) =>
                    _update(() => _accountReconciliationReminder = value),
              ),
              _NotificationSwitch(
                title: 'LOC/MOC 마감 임박 알림',
                subtitle: '미국 거래일 일반 LOC 마감 30분 전 · 조기 폐장 반영',
                value: _locDeadlineReminder,
                enabled: _enabled,
                onChanged: (value) =>
                    _update(() => _locDeadlineReminder = value),
              ),
              const Divider(height: 20, color: AppColors.border),
              _NotificationSwitch(
                key: const ValueKey('notification-protection-alert'),
                title: '보호 장치 발동 알림',
                subtitle: '서킷브레이커 등 매수 차단 발동 시 즉시 알림',
                value: _protectionAlert,
                enabled: _enabled,
                onChanged: (value) => _update(() => _protectionAlert = value),
              ),
              _NotificationSwitch(
                key: const ValueKey('notification-order-resolution-alert'),
                title: '주문 해소 결과 알림',
                subtitle: '결과불명 주문의 체결/미체결 대사 판정 즉시 알림',
                value: _orderResolutionAlert,
                enabled: _enabled,
                onChanged: (value) =>
                    _update(() => _orderResolutionAlert = value),
              ),
              _NotificationSwitch(
                key: const ValueKey('notification-price-stale-alert'),
                title: '시세 데이터 지연 알림',
                subtitle: '동파 가격 데이터가 최신 거래일보다 뒤처졌을 때 즉시 알림',
                value: _priceStaleAlert,
                enabled: _enabled,
                onChanged: (value) => _update(() => _priceStaleAlert = value),
              ),
              const SizedBox(height: 12),
              _ReminderTimePicker(
                enabled: _enabled,
                hour: _hour,
                minute: _minute,
                onHourChanged: (value) => _update(() => _hour = value),
                onMinuteChanged: (value) => _update(() => _minute = value),
              ),
              const SizedBox(height: 8),
              _NotificationSwitch(
                title: '미국 장 휴장일 알림 건너뛰기',
                subtitle: '주말과 NYSE 휴장일에는 운용 알림을 예약하지 않습니다',
                value: _skipWeekends,
                enabled: _enabled,
                onChanged: (value) => _update(() => _skipWeekends = value),
              ),
              const SizedBox(height: 12),
              _NotificationSchedulePreview(
                settings: draftSettings,
                permissionState: permissionState,
                profile: profile,
                profileLoading: notificationProfile.isLoading,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('notification-test-send'),
                onPressed: _enabled && !_saving && !_testingNotification
                    ? _sendTestNotification
                    : null,
                icon: _testingNotification
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.notification_add_outlined, size: 18),
                label: Text(_testingNotification ? '전송 중' : '테스트 알림 보내기'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accentLight,
                  side: const BorderSide(color: AppColors.accent),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: const RoundedRectangleBorder(),
                ),
              ),
              const SizedBox(height: 10),
              ElevatedButton.icon(
                key: const ValueKey('notification-settings-save'),
                onPressed: _saving || !_dirty ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.black,
                        ),
                      )
                    : const Icon(Icons.notifications_active_outlined, size: 18),
                label: Text(_saving ? '저장 중' : '알림 설정 저장'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: const RoundedRectangleBorder(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NotificationSwitch extends StatelessWidget {
  const _NotificationSwitch({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: value,
        activeThumbColor: AppColors.accent,
        title: Text(
          title,
          style: TextStyle(
            color: enabled ? AppColors.textPrimary : AppColors.textMuted,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle!,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 11,
                ),
              ),
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}

// ── 백업/복원 ─────────────────────────────────────────────────────────────────
//
// 공유 창(share_plus)·파일 픽커(file_selector)는 각각 [_export]/[_import]의
// 마지막 단계에서만 호출된다 — 위젯 테스트는 버튼 렌더링까지만 검증하고 실제
// 플러그인 호출(tap)은 하지 않는다.

class BackupSection extends ConsumerStatefulWidget {
  const BackupSection({super.key, this.initiallyExpanded = false});
  final bool initiallyExpanded;

  @override
  ConsumerState<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends ConsumerState<BackupSection> {
  Map<String, dynamic>? _lastRestore;
  @override
  void initState() {
    super.initState();
    _loadRestoreSummary();
  }

  Future<void> _loadRestoreSummary() async {
    try {
      final last = await ref.read(backupServiceProvider).lastRestoreSummary();
      if (mounted && last != null) setState(() => _lastRestore = last);
    } catch (_) {
      /* The latest import result is also shown immediately. */
    }
  }

  bool _exporting = false;
  bool _importing = false;

  void _snack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.statusError : AppColors.statusOk,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final path = await ref.read(backupServiceProvider).exportBundle();
      await Share.shareXFiles([XFile(path)]);
    } catch (_) {
      _snack('백업을 내보내지 못했습니다. 저장 공간과 공유 앱을 확인하세요.', isError: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<bool> _confirmOverwrite(BackupPreview preview) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text(
          '백업 가져오기',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        scrollable: true,
        content: Text(
          [
            '생성 시각 · ${preview.createdAt == null ? "기록 없음" : localMinuteStamp(preview.createdAt!)}',
            '변경할 설정·기록 파일 ${preview.changed.length}개',
            ...preview.changed,
            if (preview.orders != null)
              '백업 주문 ${preview.orders}건 · 이 기기에 추가할 주문 ${preview.newOrders}건',
            if (preview.invalid.isNotEmpty)
              '복원 불가 · ${preview.invalid.join(", ")}',
            if (preview.ignored > 0) '지원 범위 밖 ${preview.ignored}개',
            '복원하면 낮 사전승인과 자동 주문 승인이 해제되고 HALT가 설정됩니다.',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              '취소',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.warning),
            child: const Text('덮어쓰기', style: TextStyle(color: Colors.black)),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _import() async {
    setState(() => _importing = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'JSON', extensions: ['json']),
        ],
      );
      final path = file?.path;
      if (path == null) {
        if (mounted) setState(() => _importing = false);
        return;
      }
      if (!mounted) return;
      final content = await File(path).readAsString();
      final service = ref.read(backupServiceProvider);
      final preview = await service.preview(content);
      if (!mounted) return;
      final confirmed = await _confirmOverwrite(preview);
      if (!confirmed) {
        if (mounted) setState(() => _importing = false);
        return;
      }
      if (!mounted) return;
      final cleared = await ref
          .read(daytimePreApprovalProvider.notifier)
          .clear();
      if (!cleared) {
        throw StateError('기기의 낮 사전승인을 해제하지 못해 복원을 중지했습니다.');
      }
      final result = await service.restoreBundle(content);
      if (!mounted) return;
      ref.read(dongpaAutomationProvider.notifier).stop();
      ref.invalidate(haltTrippedProvider);
      ref.invalidate(haltReasonProvider);
      ref.invalidate(trackedOrdersProvider);
      ref.invalidate(brokerObservationProvider);
      setState(
        () => _lastRestore = {
          'at': DateTime.now().toUtc().toIso8601String(),
          'restored': result.restoredCount,
          'ignored': result.ignoredCount,
          'failed': result.failedFiles,
        },
      );
      _snack(
        '복원 ${result.restoredCount} · 무시 ${result.ignoredCount} · '
        '실패 ${result.failedCount}. HALT가 설정되었습니다. 앱 재시작 후 계좌·주문을 대사하세요.',
        isError: result.failedCount > 0,
      );
    } catch (_) {
      _snack('백업을 가져오지 못했습니다. 파일 형식과 최근 복원 결과를 확인하세요.', isError: true);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsPanel(
      title: '백업',
      initiallyExpanded: widget.initiallyExpanded,
      subtitle: '설정·운용 기록 내보내기/가져오기',
      icon: Icons.backup_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'API 키와 계좌 식별 키는 백업에 포함되지 않습니다. 복원 후 거래는 중단됩니다. '
            '새 기기에서는 이전 주문 기록의 계좌 연결을 별도로 확인해야 합니다.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 12),
          if (_lastRestore case final report?) ...[
            Text(
              '마지막 복원 · ${localMinuteStamp(DateTime.parse(report["at"] as String))}\n복원 ${report["restored"]}개 · 제외 ${report["ignored"]}개',
            ),
            if ((report['failed'] as List).isNotEmpty)
              Text(
                '실패 항목 · ${(report["failed"] as List).where(backupWhitelistFileNames.contains).join(", ")}\n저장 공간과 백업을 확인하고 해당 내역을 다시 검토하세요.',
              ),
            const SizedBox(height: 8),
          ],
          OutlinedButton.icon(
            key: const ValueKey('backup-export-button'),
            onPressed: _exporting ? null : _export,
            icon: _exporting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.ios_share_outlined, size: 18),
            label: Text(_exporting ? '내보내는 중' : '백업 내보내기'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.accentLight,
              side: const BorderSide(color: AppColors.accent),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: const RoundedRectangleBorder(),
            ),
          ),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            key: const ValueKey('backup-import-button'),
            onPressed: _importing ? null : _import,
            icon: _importing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.file_open_outlined, size: 18),
            label: Text(_importing ? '가져오는 중' : '백업 가져오기'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: const RoundedRectangleBorder(),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReminderTimePicker extends StatelessWidget {
  const _ReminderTimePicker({
    required this.enabled,
    required this.hour,
    required this.minute,
    required this.onHourChanged,
    required this.onMinuteChanged,
  });

  final bool enabled;
  final int hour;
  final int minute;
  final ValueChanged<int> onHourChanged;
  final ValueChanged<int> onMinuteChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '알림 시간',
            style: TextStyle(
              color: enabled ? AppColors.textSecondary : AppColors.textMuted,
              fontSize: 13,
            ),
          ),
        ),
        SizedBox(
          width: 96,
          child: _TimeDropdown(
            value: hour,
            enabled: enabled,
            values: List.generate(24, (index) => index),
            labelBuilder: (value) => value.toString().padLeft(2, '0'),
            onChanged: onHourChanged,
          ),
        ),
        const SizedBox(width: 8),
        const Text(':', style: TextStyle(color: AppColors.textSecondary)),
        const SizedBox(width: 8),
        SizedBox(
          width: 96,
          child: _TimeDropdown(
            value: minute,
            enabled: enabled,
            values: const [0, 15, 30, 45],
            labelBuilder: (value) => value.toString().padLeft(2, '0'),
            onChanged: onMinuteChanged,
          ),
        ),
      ],
    );
  }
}

class _NotificationSchedulePreview extends StatefulWidget {
  const _NotificationSchedulePreview({
    required this.settings,
    required this.permissionState,
    required this.profile,
    required this.profileLoading,
  });

  final NotificationSettings settings;
  final AsyncValue<DongpaNotificationPermissionState> permissionState;
  final DongpaNotificationProfile? profile;
  final bool profileLoading;

  @override
  State<_NotificationSchedulePreview> createState() =>
      _NotificationSchedulePreviewState();
}

class _NotificationSchedulePreviewState
    extends State<_NotificationSchedulePreview> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final allPlans = buildDongpaNotificationPlan(
      settings: widget.settings,
      now: tz.TZDateTime.now(tz.local),
      horizonDays: 7,
      profile: widget.profile,
    );
    final plans = _showAll ? allPlans : allPlans.take(3).toList();

    return Container(
      key: const ValueKey('notification-schedule-preview'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '예약 미리보기',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _permissionLabel(widget.permissionState, widget.settings.enabled),
            style: TextStyle(
              color: _permissionColor(
                widget.permissionState,
                widget.settings.enabled,
              ),
              fontSize: 11,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _profileLabel(widget.profile, widget.profileLoading),
            style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: 11,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '표시 ${plans.length}건 / 예약 후보 ${allPlans.length}건',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          if (plans.isEmpty)
            const Text(
              '예약될 알림이 없습니다',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          else
            for (final plan in plans)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${_formatReminder(plan)} · ${plan.title}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ),
          if (allPlans.length > plans.length) ...[
            const SizedBox(height: 6),
            OutlinedButton.icon(
              key: const ValueKey('notification-preview-show-all'),
              onPressed: () => setState(() => _showAll = true),
              icon: const Icon(Icons.expand_more_outlined, size: 16),
              label: Text('예약 전체 보기 (${allPlans.length - plans.length}건 남음)'),
            ),
          ],
        ],
      ),
    );
  }

  static String _permissionLabel(
    AsyncValue<DongpaNotificationPermissionState> value,
    bool enabled,
  ) {
    if (!enabled) return '알림 꺼짐';
    return value.when(
      loading: () => '권한 상태 확인 중',
      error: (error, _) => '권한 상태 확인 실패',
      data: (state) {
        if (!state.notificationsEnabled) return '기기 알림 권한 꺼짐';
        if (!state.exactAlarmsEnabled) {
          return '정확한 예약 권한 없음 · 일반 예약으로 대체';
        }
        return '권한 정상 · 정확한 예약 가능';
      },
    );
  }

  static Color _permissionColor(
    AsyncValue<DongpaNotificationPermissionState> value,
    bool enabled,
  ) {
    if (!enabled) return AppColors.textMuted;
    return value.maybeWhen(
      data: (state) {
        if (!state.notificationsEnabled) return AppColors.statusError;
        if (!state.exactAlarmsEnabled) return AppColors.warning;
        return AppColors.statusOk;
      },
      orElse: () => AppColors.textMuted,
    );
  }

  static String _profileLabel(
    DongpaNotificationProfile? profile,
    bool profileLoading,
  ) {
    if (profileLoading) return '운용 상태 확인 중';
    if (profile == null) return '운용 상태 미확인 · 설정 기준 예약';
    final active = <String>[
      if (profile.dailyOrderActive) '오늘 주문',
      if (profile.brokerChecklistActive) '브로커 확인',
      if (profile.accountReconciliationActive) '계좌 대사',
    ];
    if (active.isEmpty) return '운용 상태 기준 예약 대상 없음';
    return '운용 상태 기준: ${active.join(', ')}';
  }

  static String _formatReminder(DongpaNotificationPlan plan) {
    if (plan.kind != DongpaNotificationKind.locDeadline) {
      return '${_formatPlanTime(plan.scheduledAt)} ${plan.scheduledAt.timeZoneName}';
    }
    final et = tz.TZDateTime.from(
      plan.scheduledAt,
      tz.getLocation('America/New_York'),
    );
    final korea = tz.TZDateTime.from(
      plan.scheduledAt,
      tz.getLocation('Asia/Seoul'),
    );
    return '미국 거래일 ${_formatPlanTime(et)} ET · 한국 ${_formatPlanTime(korea)}';
  }

  static String _formatPlanTime(tz.TZDateTime value) {
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    final hour = value.hour.toString().padLeft(2, '0');
    final minute = value.minute.toString().padLeft(2, '0');
    return '$month/$day $hour:$minute';
  }
}

class _TimeDropdown extends StatelessWidget {
  const _TimeDropdown({
    required this.value,
    required this.enabled,
    required this.values,
    required this.labelBuilder,
    required this.onChanged,
  });

  final int value;
  final bool enabled;
  final List<int> values;
  final String Function(int) labelBuilder;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<int>(
      initialValue: value,
      isExpanded: true,
      dropdownColor: AppColors.surface,
      decoration: InputDecoration(
        filled: true,
        fillColor: AppColors.surfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border),
        ),
      ),
      items: [
        for (final item in values)
          DropdownMenuItem<int>(value: item, child: Text(labelBuilder(item))),
      ],
      onChanged: enabled
          ? (value) {
              if (value != null) onChanged(value);
            }
          : null,
    );
  }
}

// ── 공용 입력 필드 ────────────────────────────────────────────────────────────

class _SettingsField extends StatelessWidget {
  const _SettingsField({
    super.key,
    required this.controller,
    required this.label,
    required this.hint,
    this.obscureText = false,
    this.keyboardType,
    this.suffixIcon,
    this.validator,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final bool obscureText;
  final TextInputType? keyboardType;
  final Widget? suffixIcon;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          obscureText: obscureText,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          keyboardType: keyboardType,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: AppColors.textMuted, fontSize: 14),
            filled: true,
            fillColor: AppColors.surfaceVariant,
            suffixIcon: suffixIcon,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.accent, width: 1.5),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.statusError),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: AppColors.statusError, width: 1.5),
            ),
          ),
          validator: validator,
        ),
      ],
    );
  }
}

// ── 테스트 결과 배너 ──────────────────────────────────────────────────────────

class _TestResultBanner extends StatelessWidget {
  const _TestResultBanner({required this.message, required this.isOk});

  final String message;
  final bool isOk;

  @override
  Widget build(BuildContext context) {
    final color = isOk ? AppColors.statusOk : AppColors.statusError;
    final icon = isOk ? Icons.check_circle_outline : Icons.error_outline;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: color, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

enum _ConnectionStepStatus { pass, fail, skipped }

class _ConnectionStepResult {
  const _ConnectionStepResult({
    required this.label,
    required this.detail,
    required this.status,
  });

  final String label;
  final String detail;
  final _ConnectionStepStatus status;
}

class _ConnectionChecklist extends StatelessWidget {
  const _ConnectionChecklist({required this.steps, this.title = 'KIS 연결 검증'});

  final List<_ConnectionStepResult> steps;
  final String title;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: title,
      child: Column(
        children: [
          for (final step in steps) ...[
            _ConnectionStepRow(step: step),
            if (step != steps.last)
              const Divider(height: 16, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

class _ConnectionStepRow extends StatelessWidget {
  const _ConnectionStepRow({required this.step});

  final _ConnectionStepResult step;

  @override
  Widget build(BuildContext context) {
    final color = switch (step.status) {
      _ConnectionStepStatus.pass => AppColors.statusOk,
      _ConnectionStepStatus.fail => AppColors.statusError,
      _ConnectionStepStatus.skipped => AppColors.warning,
    };
    final icon = switch (step.status) {
      _ConnectionStepStatus.pass => Icons.check_circle_outline,
      _ConnectionStepStatus.fail => Icons.error_outline,
      _ConnectionStepStatus.skipped => Icons.info_outline,
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                step.label,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                step.detail,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── 액션 버튼 ─────────────────────────────────────────────────────────────────

class _ActionButtons extends StatelessWidget {
  const _ActionButtons({
    required this.saving,
    required this.testing,
    required this.onSave,
    required this.onTest,
  });

  final bool saving;
  final bool testing;
  final VoidCallback? onSave;
  final VoidCallback onTest;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: testing || saving ? null : onTest,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.accent,
              side: BorderSide(color: AppColors.accent),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: const RoundedRectangleBorder(),
            ),
            child: testing
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.accent,
                    ),
                  )
                : const Text('입력값 연결 검사'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ElevatedButton(
            onPressed: testing || saving ? null : onSave,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.background,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: const RoundedRectangleBorder(),
            ),
            child: saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.background,
                    ),
                  )
                : const Text('검사한 계좌 적용'),
          ),
        ),
      ],
    );
  }
}
