import '../../domain/orders/manual_order_approval.dart';
import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../providers/orders_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_error_mapper.dart' show formatOrderSubmitFailure;
import '../../data/kis/kis_repository.dart';
import '../../data/strategy/strategy_settings_store.dart';
import '../../domain/account/account_models.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/config/notification_settings.dart';
import '../../domain/dongpa/dongpa_execution_exception.dart';
import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/strategy/kis_self_trade_guard.dart';
import '../../providers/broker_provider.dart';
import '../../providers/kis_provider.dart';
import '../../providers/dongpa_provider.dart';
import '../../providers/order_coordinator_provider.dart'
    show bigloopCoordinationProvider;
import '../../providers/notification_provider.dart';
import '../../providers/security_provider.dart';
import '../widgets/status_chip.dart';
import '../widgets/order_review_action.dart';
import '../widgets/money_text.dart';
import '../../providers/order_color_mode_provider.dart';
import '../widgets/section_card.dart';
import '../verification/verification_page.dart';
import '../theme/colors.dart';
import 'ops_order_section.dart';
import 'ops_shared.dart';

// KIS 문구는 test/operations_tab_test.dart에서 그대로 고정 검증되므로 KIS는
// 리팩터 이전 문구를 그대로 유지하고, 키움은 브로커 라벨만 병렬로 추가한다.
String _liveOrderConfigRequiredMessage(BrokerId? brokerId) =>
    switch (brokerId) {
      BrokerId.kiwoom => '키움 설정이 필요합니다 (설정 탭에서 API 키 입력)',
      _ => 'KIS 설정이 필요합니다 (설정 탭에서 API 키 입력)',
    };

/// 동파 "라이브 주문" 서브시스템(게이트+폼+로그). 다른 어떤 상태에도
/// 의존하지 않는 완전히 자기완결적인 위젯이라 파라미터 없이 자체적으로
/// dongpaStateProvider/brokerConfig 등을 조달한다.
class DongpaLiveOrderSection extends ConsumerWidget {
  const DongpaLiveOrderSection({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gateway = ref.watch(
      orderSubmissionRepositoryProvider('dongpa_soxl').future,
    );
    return _AccountOrderForm(key: ObjectKey(gateway));
  }
}

class _AccountOrderForm extends ConsumerStatefulWidget {
  const _AccountOrderForm({super.key});
  @override
  ConsumerState<_AccountOrderForm> createState() =>
      _DongpaLiveOrderSectionState();
}

class _DongpaLiveOrderSectionState extends ConsumerState<_AccountOrderForm> {
  final _formKey = GlobalKey<FormState>();
  final _symbolCtrl = TextEditingController();
  final _qtyCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();

  bool _gateOpen = false;
  bool _manualOrderFallback = false;
  String _exchange = 'NASD';
  String _side = 'buy';
  String _method = 'LOC';
  String? _selectedCandidateId;
  String? _selectedCandidateSourceDate;
  String? _selectedCandidateReason;
  bool _submitInFlight = false;
  bool _submitting = false;
  bool _confirmingCancellation = false;
  final _unknownCancellations = <_LiveOrderLogEntry>{};
  String? _cancelingOrderNo;
  String? _resultMessage;
  bool _resultOk = false;
  final List<_LiveOrderLogEntry> _liveOrderLogs = [];
  _LiveOrderFailure? _lastFailure;
  OrderableAmount? _lastOrderableCheck;
  @override
  void dispose() {
    _symbolCtrl.dispose();
    _qtyCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  Future<void> _openGate() async {
    final ok = await ref
        .read(appLockServiceProvider)
        .authenticate(reason: '주문 실행을 위해 인증이 필요합니다');
    if (!ok || !mounted) return;
    setState(() => _gateOpen = true);
    HapticFeedback.mediumImpact();
  }

  void _selectCandidate(OrderPrepCandidate candidate) {
    setState(() {
      _manualOrderFallback = false;
      _selectedCandidateId = candidate.id;
      _selectedCandidateSourceDate = candidate.line.sourceDate;
      _selectedCandidateReason = orderPrepReason(candidate.line);
      _symbolCtrl.text = candidate.symbol;
      _qtyCtrl.text = candidate.line.qty.toString();
      _priceCtrl.text = candidate.line.brokerPrice;
      _side = candidate.side;
      _method = candidate.method;
      _exchange = candidate.exchange;
      _resultMessage = null;
      _lastFailure = null;
    });
  }

  void _useManualFallback() {
    setState(() {
      _manualOrderFallback = true;
      _selectedCandidateId = null;
      _selectedCandidateSourceDate = null;
      _selectedCandidateReason = null;
      _symbolCtrl.clear();
      _qtyCtrl.clear();
      _priceCtrl.clear();
      _side = 'buy';
      _method = 'LOC';
      _exchange = 'NASD';
      _resultMessage = null;
      _lastFailure = null;
    });
  }

  void _markManualEdit() {
    setState(() {
      if (_manualOrderFallback) {
        _lastFailure = null;
        _resultMessage = null;
        return;
      }
      _manualOrderFallback = true;
      _selectedCandidateId = null;
      _selectedCandidateSourceDate = null;
      _selectedCandidateReason = null;
      _method = 'LOC';
      _resultMessage = null;
      _lastFailure = null;
    });
  }

  _LiveOrderDraft _currentDraft(
    BrokerConfigStatus? brokerConfig,
    String? accountNo,
  ) {
    final paper =
        strategyRunModeOf(
          ref.read(strategyRunStatesProvider).asData?.value,
          'dongpa_soxl',
        ) ==
        'paper_enabled';
    return _LiveOrderDraft(
      symbol: _symbolCtrl.text.trim().toUpperCase(),
      exchange: _exchange,
      side: _side,
      method: _method,
      qty: _normalizedOrderNumber(_qtyCtrl.text),
      price: _normalizedOrderNumber(_priceCtrl.text),
      account: paper ? '가상 지갑' : maskedBrokerAccount(accountNo),
      environment: paper ? '페이퍼' : (brokerConfig?.isMock == true ? '모의' : '실전'),
      sourceDate: _selectedCandidateSourceDate,
      reason: _selectedCandidateReason,
      source: _manualOrderFallback ? '수동 입력' : 'Order Prep 후보',
      candidateId: _selectedCandidateId,
      manualFallback: _manualOrderFallback,
    );
  }

  /// 자전가드 판정(ADR-0008). guard off면 coordination을 읽지 않아 기존
  /// 경로가 그대로다.
  KisSelfTradeGuardDecision _guardDecision(
    List<DongpaOrderLine> lines, {
    required bool watch,
  }) {
    final settings =
        (watch
                ? ref.watch(kisSelfTradeGuardProvider)
                : ref.read(kisSelfTradeGuardProvider))
            .valueOrNull ??
        KisSelfTradeGuardSettings.defaults;
    final coordination = settings.conflictResolutionActive
        ? (watch
                  ? ref.watch(bigloopCoordinationProvider)
                  : ref.read(bigloopCoordinationProvider))
              .valueOrNull
        : null;
    return evaluateSelfTradeGuard(
      settings: settings,
      coordination: coordination,
      lines: lines,
      strategyId: 'dongpa_soxl',
      todayDate: _guardToday().toIso8601String().substring(0, 10),
    );
  }

  DateTime _guardToday() {
    // today_tab._guardToday와 동일한 시계 소스 — 화면별로 시계가 갈리면 날짜
    // 경계에서 서로 다른 buyskip-* id가 만들어져 멱등 append가 무력화된다.
    final config = ref.read(dongpaConfigProvider).valueOrNull;
    final now = ref.read(dongpaNowProvider);
    if (config == null) return DateTime(now.year, now.month, now.day);
    return dongpaOperatingDate(config, now: now);
  }

  Future<void> _recordSelfTradeGuardBuySkip() async {
    final lines =
        ref.read(dongpaStateProvider).valueOrNull?.orderLines ??
        const <DongpaOrderLine>[];
    final decision = _guardDecision(lines, watch: false);
    if (!decision.shouldRecordBuySkipped) return;
    final settings =
        ref.read(kisSelfTradeGuardProvider).valueOrNull ??
        KisSelfTradeGuardSettings.defaults;
    if (!settings.autoApplyActive) {
      final confirmed = await _showGuardRecordDialog(decision);
      if (!confirmed || !mounted) return;
    }
    final today = _guardToday();
    await ref
        .read(dongpaExecutionExceptionStoreProvider)
        .append(
          DongpaExecutionException(
            id: DongpaExecutionException.buySkippedId('dongpa_soxl', today),
            type: DongpaExecutionExceptionType.buySkipped,
            date: DongpaExecutionException.dayKey(today),
            reason: 'self_trade_guard',
          ),
        );
    if (!mounted) return;
    ref.invalidate(dongpaExecutionExceptionsProvider);
    ref.invalidate(dongpaStateProvider);
  }

  Future<bool> _showGuardRecordDialog(
    KisSelfTradeGuardDecision decision,
  ) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            backgroundColor: AppColors.surface,
            title: const Text(
              '자전가드 기록',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DialogRow('날짜', decision.todayDate),
                _DialogRow(
                  '내용',
                  '매수 ${decision.skippedBuyLines.length}건 당일 스킵 기록',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('닫기'),
              ),
              ElevatedButton(
                key: const ValueKey('live-order-guard-record-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                ),
                child: const Text('기록', style: TextStyle(color: Colors.black)),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _submit(
    BrokerConfigStatus? brokerConfig,
    String? accountNo, {
    _LiveOrderFailure? retry,
  }) async {
    if (_submitInFlight) return;
    if (!_formKey.currentState!.validate()) return;
    _submitInFlight = true;
    final draft = retry?.draft ?? _currentDraft(brokerConfig, accountNo);
    if (brokerConfig?.isMock == false && draft.candidateId == null) {
      setState(() {
        _resultOk = false;
        _resultMessage = '실전 환경 주문은 Order Prep 후보 선택이 필요합니다';
      });
      _submitInFlight = false;
      return;
    }
    // 자전가드(ADR-0008): 당일 제외로 판정된 매수 후보는 제출하지 않는다.
    // guard off면 판정이 inactive라 이 분기는 절대 타지 않는다.
    if (draft.side == 'buy' && draft.sourceDate != null) {
      final lines =
          ref.read(dongpaStateProvider).valueOrNull?.orderLines ??
          const <DongpaOrderLine>[];
      final decision = _guardDecision(lines, watch: false);
      if (decision.skippedBuyLines.any(
        (l) => l.sourceDate == draft.sourceDate,
      )) {
        setState(() {
          _resultOk = false;
          _resultMessage = '자전가드: 당일 제외 — 매수는 다음 운영일 재계산';
        });
        _submitInFlight = false;
        return;
      }
    }
    try {
      final repo = await ref.read(
        orderSubmissionRepositoryProvider('dongpa_soxl').future,
      );
      if (!mounted) return;
      if (!identical(
        brokerConfig,
        await ref.read(activeBrokerConfigStatusProvider.future),
      )) {
        throw const BusinessError('계좌 설정이 변경되었습니다. 주문을 다시 확인하세요.');
      }
      if (!mounted) return;
      if (repo == null) {
        throw BusinessError(
          _liveOrderConfigRequiredMessage(brokerConfig?.brokerId),
        );
      }
      if (draft.account != repo.orderAccountLabel ||
          draft.environment != repo.orderEnvironmentLabel) {
        throw const BusinessError('주문 환경이나 계좌가 변경되었습니다. 새로 확인하세요.');
      }
      if (repo is ManualOrderSubmission &&
          brokerConfig?.isMock == false &&
          (accountNo == null ||
              repo.accountNo != accountNo ||
              repo.brokerId != brokerConfig?.brokerId)) {
        if (mounted) {
          setState(() {
            _resultOk = false;
            _resultMessage = '계좌가 변경되었습니다. 주문 화면을 새로고침하고 다시 확인하세요.';
          });
        }
        return;
      }
      if (draft.method == 'MOC' &&
          repo.brokerId == BrokerId.kis &&
          repo.isMock &&
          !repo.isPaperWallet) {
        throw const BusinessError('KIS 모의투자는 지정가만 지원합니다. MOC는 가상 지갑에서 연습하세요.');
      }
      OrderableAmount? orderableCheck;
      if (draft.side == 'buy') {
        try {
          orderableCheck = await repo.getOrderableAmount(
            symbol: draft.symbol,
            exchange: draft.exchange,
            price: draft.price,
          );
          final requestedQty = int.tryParse(draft.qty) ?? 0;
          if (!mounted) return;
          if (!coversBuy(orderableCheck, draft.price, requestedQty)) {
            setState(() {
              _resultOk = false;
              _resultMessage =
                  '주문 가능 USD 금액 또는 수량을 확인하세요. 증권사 앱에서 잔액을 확인한 뒤 다시 조회하세요.';
              _lastOrderableCheck = orderableCheck;
            });
            return;
          }
        } catch (_) {
          if (!mounted) return;
          setState(() {
            _resultOk = false;
            _resultMessage = '주문 가능 금액 조회에 실패해 전송하지 않았습니다. 계좌 연결을 확인하세요.';
          });
          return;
        }
      }
      setState(() => _lastOrderableCheck = orderableCheck);
      final confirmed = await _showConfirmDialog(draft, repo);
      if (!confirmed || !mounted) {
        return;
      }
      setState(() {
        _submitting = true;
        _resultMessage = null;
      });
      try {
        if (!identical(
          repo,
          ref
              .read(orderSubmissionRepositoryProvider('dongpa_soxl'))
              .asData
              ?.value,
        )) {
          throw const BusinessError('주문 계좌 또는 운용 모드가 변경되었습니다.');
        }
        final orderDate = dateCompact(ref.read(orderClockProvider)());
        final result = await submitManuallyApprovedOrder(
          repo,
          approvedAt: ref.read(orderClockProvider)(),
          verifySession: captureManualSession(ref),
          symbol: draft.symbol,
          exchange: draft.exchange,
          side: draft.side,
          qty: draft.qty,
          price: draft.price,
          method: draft.method,
        );
        if (!mounted) return;
        HapticFeedback.mediumImpact();
        setState(() {
          _resultOk = true;
          _resultMessage =
              '주문 접수 · ${result.orderNo} (${result.orderTime}) · 체결 여부는 별도 확인';
          _liveOrderLogs.insert(
            0,
            _LiveOrderLogEntry(
              orderNo: result.orderNo,
              orderTime: result.orderTime,
              draft: draft,
              origin: repo,
              tradingDate: orderDate,
            ),
          );
          _lastFailure = null;
          _gateOpen = false;
          _manualOrderFallback = false;
          _selectedCandidateId = null;
          _selectedCandidateSourceDate = null;
          _selectedCandidateReason = null;
          _symbolCtrl.clear();
          _qtyCtrl.clear();
          _priceCtrl.clear();
        });
        // 자전가드(ADR-0008): 매도 제출 성공 시점에만 buySkipped를 기록한다.
        if (draft.side == 'sell') {
          try {
            await _recordSelfTradeGuardBuySkip();
          } catch (_) {
            if (mounted) {
              setState(
                () => _resultMessage =
                    '주문 접수 ${result.orderNo} · 매수 미집행 기록을 확인하세요.',
              );
            }
          }
        }
        if (!mounted) return;
        ref.invalidate(accountSnapshotProvider);
        ref.invalidate(dongpaStateProvider);
        ref.invalidate(dongpaPriceDataProvider);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _resultOk = false;
          if (isOrderResultUnknown(e)) {
            _gateOpen = false;
            _lastFailure = null;
            _resultMessage = '주문 결과 확인 중 · 증권사 접수와 체결 내역을 대조하세요.';
            return;
          }
          _resultMessage = '주문 실패: ${formatOrderSubmitFailure(e)}';
          _lastFailure = _LiveOrderFailure(
            draft: draft,
            error: formatOrderSubmitFailure(e),
            retryRequiresFreshConfirmation: brokerConfig?.isMock != true,
          );
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _resultOk = false;
          _resultMessage = '주문 준비 실패: ${formatOrderSubmitFailure(e)}';
        });
      }
    } finally {
      if (mounted) ref.invalidate(trackedOrdersProvider);
      _submitInFlight = false;
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _cancelLiveOrder(_LiveOrderLogEntry entry) async {
    if (_unknownCancellations.contains(entry) ||
        entry.cancelOrderNo != null ||
        _confirmingCancellation ||
        _cancelingOrderNo != null) {
      return;
    }
    _confirmingCancellation = true;
    try {
      final confirmed = await _showCancelConfirmDialog(entry);
      if (!confirmed || !mounted) return;

      setState(() {
        _cancelingOrderNo = entry.orderNo;
        _resultMessage = null;
      });
      final repo = entry.origin;
      final result = await ref
          .read(orderCancellationProvider)
          .cancel(
            origin: repo,
            original: PendingOrder(
              orderNo: entry.orderNo,
              symbol: entry.draft.symbol,
              exchange: entry.draft.exchange,
              side: entry.draft.side,
              qty: entry.draft.qty,
              remainingQty: entry.draft.qty,
              price: double.parse(entry.draft.price),
              orderTime: entry.orderTime,
              tradingDate: entry.tradingDate,
            ),
            isCurrent: () =>
                mounted &&
                identical(
                  repo,
                  ref
                      .read(orderSubmissionRepositoryProvider('dongpa_soxl'))
                      .asData
                      ?.value,
                ),
          );
      if (!mounted) return;
      setState(() {
        _resultOk = true;
        _resultMessage =
            '주문 취소 접수 — 취소주문번호 ${result.cancelOrderNo} (원주문 ${result.originalOrderNo})';
        final index = _liveOrderLogs.indexWhere(
          (item) => item.orderNo == entry.orderNo,
        );
        if (index >= 0) {
          _liveOrderLogs[index] = entry.copyWith(
            cancelOrderNo: result.cancelOrderNo,
          );
        }
      });
      ref.invalidate(accountSnapshotProvider);
      ref.invalidate(dongpaStateProvider);
      ref.invalidate(dongpaPriceDataProvider);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resultOk = false;
        if (isOrderResultUnknown(e)) _unknownCancellations.add(entry);
        _resultMessage = isOrderResultUnknown(e)
            ? '취소 결과 확인 중 · 증권사 미체결·체결 내역을 확인하세요.'
            : formatOrderSubmitFailure(e);
      });
    } finally {
      _confirmingCancellation = false;
      if (mounted) setState(() => _cancelingOrderNo = null);
    }
  }

  Future<bool> _showConfirmDialog(
    _LiveOrderDraft draft,
    BrokerAccountRepository gateway,
  ) async {
    // 재시도(retry) 시 실제 제출은 실패 당시 저장된 draft를 그대로 쓴다.
    // 위젯 컨트롤러(_symbolCtrl 등)를 여기서 읽으면, 실패 후 사용자가 폼을
    // 수정한 값이 확인 화면에 뜨고 제출은 옛 draft로 나가는 불일치가 생긴다.
    final isBuy = draft.side == 'buy';
    final symbol = draft.symbol;
    final qty = draft.qty;
    final color = ref.read(orderColorModeProvider).sideColor(isBuy: isBuy);
    final cents = quotedOrderCents(draft.price, int.tryParse(qty) ?? 0);
    final method = gateway.displayedMethod(draft.method);
    final mockLimit = method != draft.method;
    final label = isBuy ? '매수' : '매도';
    final sourceLabel = draft.source;
    final accountLabel = draft.account;
    final environmentLabel = draft.environment;
    final orderableCheck = _lastOrderableCheck;

    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            title: Text(
              '$label 주문 확인',
              style: TextStyle(
                color: color,
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DialogRow('환경', environmentLabel),
                _DialogRow('계좌', accountLabel),
                _DialogRow('종목', symbol),
                _DialogRow('방식', method),
                _DialogRow('거래소', draft.exchange),
                _DialogRow('수량', '$qty주'),
                _DialogRow('가격', draft.priceLabel),
                _DialogRow(
                  '주문 금액',
                  draft.method == 'MOC'
                      ? '종가 체결 시 결정'
                      : cents != null
                      ? '${formatUsd(cents / 100)} · 비용 제외'
                      : '확인 필요',
                ),
                _DialogRow('출처', sourceLabel),
                if (orderableCheck != null) ...[
                  _DialogRow(
                    '주문가능',
                    '${orderableCheck.maxOrderableQty}주 · \$${orderableCheck.orderableAmountUsd.toStringAsFixed(2)}',
                  ),
                ],
                if (draft.sourceDate != null)
                  _DialogRow('후보 기준일', draft.sourceDate!),
                if (draft.reason != null) _DialogRow('후보 근거', draft.reason!),
                if (mockLimit) ...[
                  const SizedBox(height: 8),
                  const Text(
                    '모의투자는 KIS 공식 주문구분상 LOC(34)를 지원하지 않아 지정가(00)로 전송됩니다. 실전투자는 LOC(34)로 전송됩니다.',
                    style: TextStyle(
                      color: AppColors.warning,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text(
                  '취소',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
              OrderReviewAction(
                label: '$environmentLabel $method $label 제출',
                gateway: gateway,
                color: color,
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<bool> _showCancelConfirmDialog(_LiveOrderLogEntry entry) async {
    final accountLabel = entry.draft.account;
    final environmentLabel = entry.draft.environment;

    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            backgroundColor: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            title: const Text(
              '주문 취소 확인',
              style: TextStyle(
                color: AppColors.statusError,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DialogRow('원주문', entry.orderNo),
                _DialogRow('종목', entry.draft.symbol),
                _DialogRow(
                  '방식',
                  entry.origin.displayedMethod(entry.draft.method),
                ),
                _DialogRow('거래소', entry.draft.exchange),
                _DialogRow('원주문 수량', '${entry.draft.qty}주 · 남은 수량만 취소'),
                _DialogRow('가격', entry.draft.priceLabel),
                _DialogRow('계좌', accountLabel),
                _DialogRow('환경', environmentLabel),
                const SizedBox(height: 8),
                const Text(
                  '이 앱 세션에서 제출한 주문만 취소 요청합니다. 브로커 앱의 체결/정정 상태를 별도로 확인하세요.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text(
                  '닫기',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
              ElevatedButton(
                key: const ValueKey('live-order-cancel-confirm'),
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.statusError,
                ),
                child: const Text(
                  '취소 요청',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref
        .watch(dongpaStateProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    final brokerConfig = ref
        .watch(activeBrokerConfigStatusProvider)
        .maybeWhen(data: (value) => value, orElse: () => null);
    final liveOrderAccountNo = ref
        .watch(activeBrokerRepositoryProvider)
        .maybeWhen(data: (repo) => repo?.accountNo, orElse: () => null);
    final runStates = ref
        .watch(strategyRunStatesProvider)
        .maybeWhen(
          data: (value) => value,
          orElse: () => const <StrategyRunState>[],
        );
    final orderCandidates = buildOrderPrepCandidates(
      state?.orderLines ?? const [],
    );
    final guardDecision = _guardDecision(
      state?.orderLines ?? const <DongpaOrderLine>[],
      watch: true,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (guardDecision.hasResolvedConflict) ...[
          Container(
            key: const ValueKey('live-order-guard-banner'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: AppColors.warning.withValues(alpha: 0.35),
              ),
            ),
            child: Text(
              '자전가드: 매수 ${guardDecision.skippedBuyLines.length}건 당일 제외 — 매도 우선 제출',
              style: const TextStyle(
                color: AppColors.warning,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        _LiveGateCard(
          gateOpen: _gateOpen,
          onOpen: _openGate,
          onClose: () => setState(() {
            _gateOpen = false;
            _resultMessage = null;
          }),
        ),
        const SizedBox(height: 12),
        _DongpaLiveOperationStatusCard(
          runStates: runStates,
          orderCount: state?.orderLines.length ?? 0,
        ),
        const SizedBox(height: 12),
        const _PaperSessionEntryTile(),
        const SizedBox(height: 12),
        const _VerificationEntryCard(),
        if (_resultMessage != null) ...[
          const SizedBox(height: 12),
          ResultBanner(message: _resultMessage!, isOk: _resultOk),
        ],
        if (_lastFailure != null) ...[
          const SizedBox(height: 12),
          _LiveOrderFailureCard(
            failure: _lastFailure!,
            onRetry: _lastFailure!.retryRequiresFreshConfirmation
                ? null
                : () => _submit(
                    brokerConfig,
                    liveOrderAccountNo,
                    retry: _lastFailure,
                  ),
          ),
        ],
        if (_liveOrderLogs.isNotEmpty) ...[
          const SizedBox(height: 12),
          _LiveOrderLogCard(
            entries: _liveOrderLogs,
            cancelingOrderNo: _cancelingOrderNo,
            unknown: _unknownCancellations,
            onCancel: (entry) => _cancelLiveOrder(entry),
          ),
        ],
        if (_gateOpen) ...[
          const SizedBox(height: 12),
          _OrderFormCard(
            formKey: _formKey,
            symbolCtrl: _symbolCtrl,
            qtyCtrl: _qtyCtrl,
            priceCtrl: _priceCtrl,
            candidates: orderCandidates,
            selectedCandidateId: _selectedCandidateId,
            manualFallback: _manualOrderFallback,
            exchange: _exchange,
            side: _side,
            method: _method,
            onCandidateSelected: _selectCandidate,
            onManualFallback: _useManualFallback,
            onManualEdit: _markManualEdit,
            onExchangeChanged: (v) => setState(() => _exchange = v),
            onSideChanged: (v) => setState(() {
              _manualOrderFallback = true;
              _selectedCandidateId = null;
              _selectedCandidateSourceDate = null;
              _selectedCandidateReason = null;
              _side = v;
              _method = 'LOC';
              _resultMessage = null;
            }),
          ),
          const SizedBox(height: 12),
          _SubmitButton(
            side: _side,
            method: _method,
            submitting: _submitting,
            onSubmit:
                _orderNumberError(_qtyCtrl.text, decimal: false) == null &&
                    (_method == 'MOC'
                        ? _side == 'sell' && _priceCtrl.text == '0'
                        : _orderNumberError(_priceCtrl.text, decimal: true) ==
                              null)
                ? () => _submit(brokerConfig, liveOrderAccountNo)
                : null,
          ),
        ],
      ],
    );
  }
}

// ── 운용 상태·게이트 카드 ─────────────────────────────────────────────────────

List<StrategyRunState> _upsertDongpaOperationRunState(
  List<StrategyRunState> states, {
  required String mode,
}) {
  var found = false;
  final next = [
    for (final state in states)
      if (state.strategyId == 'dongpa_soxl')
        (() {
          found = true;
          return state.copyWith(mode: mode);
        })()
      else
        state,
  ];
  if (!found) {
    next.add(
      StrategyRunState(strategyId: 'dongpa_soxl', mode: mode, notes: const []),
    );
  }
  return next;
}

Future<void> _setDongpaOperationMode(
  WidgetRef ref, {
  required String mode,
  bool forceRefresh = false,
}) async {
  final store = ref.read(strategySettingsStoreProvider);
  final loaded = await store.loadRunStates();
  final next = _upsertDongpaOperationRunState(loaded, mode: mode);
  await store.saveRunStates(next);
  final notificationRepo = ref.read(notificationSettingsRepositoryProvider);
  final currentNotifications =
      await notificationRepo.load() ?? NotificationSettings.defaults;
  await notificationRepo.save(
    mode == 'operating'
        ? currentNotifications.copyWith(
            enabled: true,
            dailyOrderReminder: true,
            brokerChecklistReminder: true,
            accountReconciliationReminder: true,
          )
        : currentNotifications.copyWith(enabled: false),
  );
  if (mode == 'operating') {
    final priceStore = ref.read(dongpaPriceStoreProvider);
    final cachedPriceData = await priceStore.load();
    if (cachedPriceData?.simCutoff != null) {
      await priceStore.save(cachedPriceData!.copyWith(clearSimCutoff: true));
    }
    if (forceRefresh) {
      final config = await ref.read(dongpaConfigProvider.future);
      final latestCachedPriceData = await priceStore.load();
      final refreshedPriceData = await ref
          .read(dongpaMarketDataFetcherProvider)
          .fetchPriceData(
            startDate: config.startDate,
            existingSimCutoff: latestCachedPriceData?.simCutoff,
          );
      await priceStore.save(refreshedPriceData);
    }
  }
  ref.invalidate(strategyRunStatesProvider);
  ref.invalidate(notificationSettingsProvider);
  ref.invalidate(dongpaPriceDataProvider);
  ref.invalidate(dongpaStateProvider);
}

class _DongpaLiveOperationStatusCard extends ConsumerWidget {
  const _DongpaLiveOperationStatusCard({
    required this.runStates,
    required this.orderCount,
  });

  final List<StrategyRunState> runStates;
  final int orderCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runState = operationsDongpaRunState(runStates);
    final isOperating = runState.mode == 'operating';
    final color = isOperating ? AppColors.statusOk : AppColors.warning;
    return Container(
      key: const ValueKey('live-dongpa-operation-status'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusChip(
                label: isOperating ? '동파법으로 운용중' : '동파법 운용 대기',
                status: isOperating ? ChipStatus.ok : ChipStatus.warn,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  orderCount == 0
                      ? '오늘 생성된 매수/매도 후보가 없습니다.'
                      : '오늘 승인 대기 $orderCount개 — Today/모니터링에서 확인·승인',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!isOperating)
            ElevatedButton.icon(
              key: const ValueKey('dongpa-operation-start'),
              onPressed: () => _setDongpaOperationMode(ref, mode: 'operating'),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('동파법 시작'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message:
                        '재시작하면 시뮬레이션 컷오프를 해제하고 가격 DB/Today 산출/알림 상태를 다시 불러옵니다.',
                    child: OutlinedButton.icon(
                      key: const ValueKey('dongpa-operation-resync'),
                      onPressed: () => _setDongpaOperationMode(
                        ref,
                        mode: 'operating',
                        forceRefresh: true,
                      ),
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: const Text('운용 재시작'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.statusOk,
                        side: const BorderSide(color: AppColors.statusOk),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('dongpa-operation-stop'),
                    onPressed: () =>
                        _setDongpaOperationMode(ref, mode: 'preview_only'),
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('운용 중단'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.warning,
                      side: const BorderSide(color: AppColors.warning),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveGateCard extends StatelessWidget {
  const _LiveGateCard({
    required this.gateOpen,
    required this.onOpen,
    required this.onClose,
  });

  final bool gateOpen;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '라이브 게이트',
      child: Row(
        children: [
          Icon(
            gateOpen ? Icons.lock_open_outlined : Icons.lock_outlined,
            color: gateOpen ? AppColors.statusOk : AppColors.textMuted,
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  gateOpen ? '게이트 열림 — 주문 가능' : '게이트 잠김',
                  style: TextStyle(
                    color: gateOpen
                        ? AppColors.statusOk
                        : AppColors.textSecondary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            key: const ValueKey('live-gate-switch'),
            value: gateOpen,
            activeThumbColor: AppColors.statusOk,
            activeTrackColor: AppColors.statusOk.withValues(alpha: 0.3),
            onChanged: (v) => v ? onOpen() : onClose(),
          ),
        ],
      ),
    );
  }
}

/// 고급 섹션 상단의 검증·시뮬레이션 진입 카드. 성과 통계·구성 스윕·페이퍼
/// 세션 카드를 모은 [VerificationPage]로 이동한다("같은 정보 한 곳" 원칙 —
/// 카드 본체는 페이지로 옮기고 여기서는 진입점만 제공한다).
class _VerificationEntryCard extends StatelessWidget {
  const _VerificationEntryCard();

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '검증·시뮬레이션',
      child: InkWell(
        key: const ValueKey('open-verification-page'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.of(context).push(VerificationPage.route()),
        child: const Row(
          children: [
            Icon(Icons.science_outlined, color: AppColors.accent, size: 20),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                '백테스트 · 스윕 · 페이퍼',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
            ),
            Icon(Icons.chevron_right, color: AppColors.accent, size: 18),
          ],
        ),
      ),
    );
  }
}

/// 모니터링 섹션의 페이퍼 세션 진입점. 동파 run mode가 `paper_enabled`일 때만
/// 보이는 한 줄 안내 타일로, 탭하면 페이퍼 카드가 있는 [VerificationPage]로
/// 이동한다(카드 본체가 아니라 진입점만 유지 — 페이퍼 운용 중 가시성 보존).
class _PaperSessionEntryTile extends ConsumerWidget {
  const _PaperSessionEntryTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runStates = ref
        .watch(strategyRunStatesProvider)
        .maybeWhen(data: (v) => v, orElse: () => const <StrategyRunState>[]);
    final dongpaMode = runStates
        .where((s) => s.strategyId == 'dongpa_soxl')
        .map((s) => s.mode)
        .followedBy(const ['preview_only'])
        .first;
    if (dongpaMode != 'paper_enabled') return const SizedBox.shrink();

    return SectionCard(
      child: InkWell(
        key: const ValueKey('open-verification-page-paper'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.of(context).push(VerificationPage.route()),
        child: const Row(
          children: [
            Icon(Icons.description_outlined, color: AppColors.accent, size: 20),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                '페이퍼 세션은 검증·시뮬레이션에서',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
            ),
            Icon(Icons.chevron_right, color: AppColors.accent, size: 18),
          ],
        ),
      ),
    );
  }
}

// ── 주문 폼 카드 ──────────────────────────────────────────────────────────────

class _OrderFormCard extends StatelessWidget {
  const _OrderFormCard({
    required this.formKey,
    required this.symbolCtrl,
    required this.qtyCtrl,
    required this.priceCtrl,
    required this.candidates,
    required this.selectedCandidateId,
    required this.manualFallback,
    required this.exchange,
    required this.side,
    required this.method,
    required this.onCandidateSelected,
    required this.onManualFallback,
    required this.onManualEdit,
    required this.onExchangeChanged,
    required this.onSideChanged,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController symbolCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController priceCtrl;
  final List<OrderPrepCandidate> candidates;
  final String? selectedCandidateId;
  final bool manualFallback;
  final String exchange;
  final String side;
  final String method;
  final ValueChanged<OrderPrepCandidate> onCandidateSelected;
  final VoidCallback onManualFallback;
  final VoidCallback onManualEdit;
  final ValueChanged<String> onExchangeChanged;
  final ValueChanged<String> onSideChanged;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '주문 입력',
      child: Form(
        key: formKey,
        child: Column(
          children: [
            _CandidateSelector(
              candidates: candidates,
              selectedCandidateId: selectedCandidateId,
              manualFallback: manualFallback,
              onCandidateSelected: onCandidateSelected,
              onManualFallback: onManualFallback,
            ),
            const SizedBox(height: 16),
            _SelectedOrderSourceSummary(
              manualFallback: manualFallback,
              selectedCandidateId: selectedCandidateId,
              method: method,
            ),
            const SizedBox(height: 16),
            _SideToggle(side: side, onChanged: onSideChanged),
            const SizedBox(height: 16),
            _SymbolField(controller: symbolCtrl, onChanged: onManualEdit),
            const SizedBox(height: 12),
            _ExchangeDropdown(
              value: exchange,
              onChanged: (value) {
                onManualEdit();
                onExchangeChanged(value);
              },
            ),
            const SizedBox(height: 12),
            _NumberField(
              controller: qtyCtrl,
              label: '수량 (주)',
              hint: '예: 3',
              isDecimal: false,
              onChanged: (_) => onManualEdit(),
              validator: (v) => _orderNumberError(v, decimal: false),
            ),
            const SizedBox(height: 12),
            if (method == 'MOC')
              const Text('종가 시장가 매도 · 체결가 미정')
            else
              _NumberField(
                controller: priceCtrl,
                label: '가격 (USD)',
                hint: '예: 42.50',
                isDecimal: true,
                onChanged: (_) => onManualEdit(),
                validator: (v) => _orderNumberError(v, decimal: true),
              ),
          ],
        ),
      ),
    );
  }
}

class _CandidateSelector extends StatelessWidget {
  const _CandidateSelector({
    required this.candidates,
    required this.selectedCandidateId,
    required this.manualFallback,
    required this.onCandidateSelected,
    required this.onManualFallback,
  });

  final List<OrderPrepCandidate> candidates;
  final String? selectedCandidateId;
  final bool manualFallback;
  final ValueChanged<OrderPrepCandidate> onCandidateSelected;
  final VoidCallback onManualFallback;

  @override
  Widget build(BuildContext context) {
    return _FormField(
      label: 'Order Prep 후보',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (candidates.isEmpty)
            const Text(
              '오늘 생성된 Order Prep 후보가 없습니다. 수동 fallback만 사용할 수 있습니다.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
            )
          else
            DropdownButtonFormField<String>(
              key: const ValueKey('live-order-candidate-select'),
              initialValue: selectedCandidateId,
              isExpanded: true,
              dropdownColor: AppColors.surface,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textPrimary,
              ),
              decoration: inputDeco(hint: 'Order Prep 후보 선택'),
              items: [
                for (final candidate in candidates)
                  DropdownMenuItem(
                    value: candidate.id,
                    child: Text(
                      candidate.label,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) {
                if (id == null) return;
                onCandidateSelected(
                  candidates.firstWhere((candidate) => candidate.id == id),
                );
              },
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('live-order-manual-fallback'),
            onPressed: onManualFallback,
            icon: const Icon(Icons.edit_note_outlined, size: 18),
            label: Text(manualFallback ? '수동 입력' : '수동 입력 fallback'),
            style: OutlinedButton.styleFrom(
              foregroundColor: manualFallback
                  ? AppColors.warning
                  : AppColors.textSecondary,
              side: BorderSide(
                color: manualFallback ? AppColors.warning : AppColors.border,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SelectedOrderSourceSummary extends StatelessWidget {
  const _SelectedOrderSourceSummary({
    required this.manualFallback,
    required this.selectedCandidateId,
    required this.method,
  });

  final bool manualFallback;
  final String? selectedCandidateId;
  final String method;

  @override
  Widget build(BuildContext context) {
    final usingCandidate = selectedCandidateId != null && !manualFallback;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: (usingCandidate ? AppColors.statusOk : AppColors.warning)
            .withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: (usingCandidate ? AppColors.statusOk : AppColors.warning)
              .withValues(alpha: 0.35),
        ),
      ),
      child: Text(
        usingCandidate ? '후보 기반 · $method' : '수동 입력 · 직접 확인 필요',
        style: TextStyle(
          color: usingCandidate ? AppColors.statusOk : AppColors.warning,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SideToggle extends StatelessWidget {
  const _SideToggle({required this.side, required this.onChanged});

  final String side;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _SideButton(
            label: '매수',
            value: 'buy',
            selected: side == 'buy',
            onTap: () => onChanged('buy'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _SideButton(
            label: '매도',
            value: 'sell',
            selected: side == 'sell',
            onTap: () => onChanged('sell'),
          ),
        ),
      ],
    );
  }
}

class _SideButton extends StatelessWidget {
  const _SideButton({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isBuy = value == 'buy';
    final color = isBuy ? AppColors.buy : AppColors.sell;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.18)
              : AppColors.surfaceVariant,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? color : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: selected ? color : AppColors.textMuted,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}

class _SymbolField extends StatelessWidget {
  const _SymbolField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return _FormField(
      label: '종목 코드',
      child: TextFormField(
        controller: controller,
        textCapitalization: TextCapitalization.characters,
        style: const TextStyle(fontSize: 14, letterSpacing: 1),
        decoration: inputDeco(hint: 'SOXL'),
        onChanged: (_) => onChanged(),
        validator: (v) {
          final symbol = v?.trim().toUpperCase() ?? '';
          if (symbol.isEmpty) return '종목 코드를 입력해 주세요';
          if (!isValidKisSymbol(symbol)) {
            return '영문/숫자/./- 조합으로 입력해 주세요';
          }
          return null;
        },
      ),
    );
  }
}

class _ExchangeDropdown extends StatelessWidget {
  const _ExchangeDropdown({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return _FormField(
      label: '거래소',
      child: DropdownButtonFormField<String>(
        key: ValueKey(value),
        initialValue: value,
        dropdownColor: AppColors.surface,
        style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
        decoration: inputDeco(hint: ''),
        items: const [
          DropdownMenuItem(value: 'NASD', child: Text('NASD (나스닥)')),
          DropdownMenuItem(value: 'NYSE', child: Text('NYSE (뉴욕증권거래소)')),
          DropdownMenuItem(value: 'AMEX', child: Text('AMEX')),
        ],
        onChanged: (v) => onChanged(v!),
      ),
    );
  }
}

String _normalizedOrderNumber(String text) => text.trim().replaceAll(',', '');

final _wholeOrderNumber = RegExp(r'^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$');
final _decimalOrderNumber = RegExp(
  r'^(?:(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]*)?|\.[0-9]+)$',
);

String? _orderNumberError(String? input, {required bool decimal}) {
  final text = input?.trim() ?? '';
  if (text.isEmpty) return decimal ? '가격을 입력해 주세요' : '수량을 입력해 주세요';
  final format = decimal ? _decimalOrderNumber : _wholeOrderNumber;
  final value = format.hasMatch(text)
      ? double.tryParse(_normalizedOrderNumber(text))
      : null;
  if (value == null || !value.isFinite || value <= 0) {
    return decimal ? '양수 가격을 입력해 주세요. 예: 1,234.50' : '수량은 1 이상의 정수로 입력해 주세요';
  }
  if (value > 1000000) {
    return decimal ? '가격이 허용 범위를 초과했습니다' : '수량이 허용 범위를 초과했습니다';
  }
  return null;
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.hint,
    required this.isDecimal,
    this.onChanged,
    this.validator,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final bool isDecimal;
  final ValueChanged<String>? onChanged;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) {
    return _FormField(
      label: label,
      child: TextFormField(
        controller: controller,
        keyboardType: TextInputType.numberWithOptions(decimal: isDecimal),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        style: const TextStyle(fontSize: 14),
        decoration: inputDeco(hint: hint),
        onChanged: onChanged,
        validator: validator,
      ),
    );
  }
}

class _FormField extends StatelessWidget {
  const _FormField({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }
}

// ── 주문 제출 버튼 ────────────────────────────────────────────────────────────

class _SubmitButton extends StatelessWidget {
  const _SubmitButton({
    required this.side,
    required this.method,
    required this.submitting,
    required this.onSubmit,
  });

  final String side;
  final String method;
  final bool submitting;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    final isBuy = side == 'buy';
    final color = isBuy ? AppColors.buy : AppColors.sell;
    final normalizedMethod = method.trim().isEmpty
        ? 'LOC'
        : method.trim().toUpperCase();
    final label = isBuy ? '$normalizedMethod 매수 승인' : '$normalizedMethod 매도 승인';
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        key: const ValueKey('live-order-submit'),
        onPressed: submitting ? null : onSubmit,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          disabledBackgroundColor: color.withValues(alpha: 0.4),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: const RoundedRectangleBorder(),
        ),
        child: submitting
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
      ),
    );
  }
}

// ── 결과 배너 ─────────────────────────────────────────────────────────────────

class _LiveOrderDraft {
  const _LiveOrderDraft({
    required this.symbol,
    required this.exchange,
    required this.side,
    required this.method,
    required this.qty,
    required this.price,
    required this.account,
    required this.environment,
    required this.sourceDate,
    required this.reason,
    required this.source,
    required this.candidateId,
    required this.manualFallback,
  });

  final String symbol;
  final String exchange;
  final String side;
  final String method;
  final String qty;
  final String price;
  final String account;
  final String environment;
  final String? sourceDate;
  final String? reason;
  final String source;
  final String? candidateId;
  final bool manualFallback;

  String get sideLabel => side == 'buy' ? '매수' : '매도';
  String get priceLabel => method == 'MOC' ? '체결가 미정' : '\$$price';
  String summary([BrokerAccountRepository? origin]) =>
      '$symbol $sideLabel ${origin?.displayedMethod(method) ?? method} $priceLabel × $qty주 · $environment';
}

class _LiveOrderLogEntry {
  const _LiveOrderLogEntry({
    required this.orderNo,
    required this.orderTime,
    required this.origin,
    required this.tradingDate,
    required this.draft,
    this.cancelOrderNo,
  });

  final String orderNo;
  final String orderTime;
  final BrokerAccountRepository origin;
  final String tradingDate;
  final _LiveOrderDraft draft;
  final String? cancelOrderNo;

  _LiveOrderLogEntry copyWith({String? cancelOrderNo}) {
    return _LiveOrderLogEntry(
      orderNo: orderNo,
      orderTime: orderTime,
      origin: origin,
      tradingDate: tradingDate,
      draft: draft,
      cancelOrderNo: cancelOrderNo ?? this.cancelOrderNo,
    );
  }
}

class _LiveOrderFailure {
  const _LiveOrderFailure({
    required this.draft,
    required this.error,
    required this.retryRequiresFreshConfirmation,
  });

  final _LiveOrderDraft draft;
  final String error;
  final bool retryRequiresFreshConfirmation;
}

class _LiveOrderFailureCard extends StatelessWidget {
  const _LiveOrderFailureCard({required this.failure, required this.onRetry});

  final _LiveOrderFailure failure;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('live-order-failure-card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.statusError.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: AppColors.statusError.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '복구 가능한 주문 실패',
            style: TextStyle(
              color: AppColors.statusError,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            failure.draft.summary(),
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            failure.error,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 8),
          if (failure.retryRequiresFreshConfirmation)
            const Text(
              '실전 환경 retry는 새 주문 확인 후 다시 제출해야 합니다',
              style: TextStyle(color: AppColors.warning, fontSize: 12),
            )
          else
            OutlinedButton.icon(
              key: const ValueKey('live-order-retry'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_outlined, size: 18),
              label: const Text('같은 후보로 재시도'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.warning,
                side: const BorderSide(color: AppColors.border),
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveOrderLogCard extends StatelessWidget {
  const _LiveOrderLogCard({
    required this.entries,
    required this.cancelingOrderNo,
    required this.unknown,
    required this.onCancel,
  });

  final List<_LiveOrderLogEntry> entries;
  final String? cancelingOrderNo;
  final Set<_LiveOrderLogEntry> unknown;
  final ValueChanged<_LiveOrderLogEntry> onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('live-order-session-log'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.statusOk.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.statusOk.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '주문 세션 로그',
            style: TextStyle(
              color: AppColors.statusOk,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '전체 ${entries.length}개 주문 세션 로그 표시',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      '${entry.orderNo} · ${entry.orderTime} · ${entry.draft.summary(entry.origin)} · 계좌 ${entry.draft.account} · ${entry.draft.source} · 기준일 ${entry.draft.sourceDate ?? '-'}'
                      '${entry.cancelOrderNo == null ? '' : ' · 취소 접수 ${entry.cancelOrderNo}'}',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: ValueKey('live-order-cancel-${entry.orderNo}'),
                    onPressed:
                        unknown.contains(entry) ||
                            entry.cancelOrderNo != null ||
                            cancelingOrderNo == entry.orderNo
                        ? null
                        : () => onCancel(entry),
                    icon: cancelingOrderNo == entry.orderNo
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.cancel_outlined, size: 16),
                    label: Text(
                      unknown.contains(entry)
                          ? '결과 확인 중'
                          : entry.cancelOrderNo == null
                          ? '취소 요청'
                          : '취소 접수',
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.statusError,
                      side: const BorderSide(color: AppColors.border),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ── 확인 다이얼로그 내 행 ──────────────────────────────────────────────────────

class _DialogRow extends StatelessWidget {
  const _DialogRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            child: Text(
              label,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
