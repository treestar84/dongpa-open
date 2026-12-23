import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/error.dart';
import '../../core/time.dart';
import '../../data/market/market_model_client.dart';
import '../../domain/bigloop/market_assessment.dart';
import '../../domain/bigloop/market_evidence.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/order_account_scope.dart';
import '../../providers/broker_provider.dart';
import '../../providers/market_allocation_provider.dart';

String _message(Object e) => e is AppError
    ? e.message
    : e is FormatException
    ? e.message
    : '조회에 실패했습니다. 연결 상태를 확인하고 다시 시도하세요.';
String _pct(double n) => '${(100 * n).toStringAsFixed(1)}%';
String _et(DateTime t) => '${DateFormat('MM/dd HH:mm').format(toEt(t))} ET';

class MarketAllocationButton extends ConsumerWidget {
  const MarketAllocationButton({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staged = ref.watch(stagedMarketReviewProvider) != null;
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        TextButton.icon(
          icon: const Icon(Icons.insights_outlined),
          label: Text(staged ? 'AI 제안 검토 중' : 'AI 시황 배분'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const MarketAllocationScreen(),
            ),
          ),
        ),
        if (staged)
          TextButton(
            onPressed: () =>
                ref.read(stagedMarketReviewProvider.notifier).state = null,
            child: const Text('기본 제안으로'),
          ),
      ],
    );
  }
}

class MarketAllocationScreen extends ConsumerStatefulWidget {
  const MarketAllocationScreen({super.key});
  @override
  ConsumerState<MarketAllocationScreen> createState() =>
      _MarketAllocationState();
}

class _MarketAllocationState extends ConsumerState<MarketAllocationScreen> {
  bool busy = false;
  String? error;
  MarketAssessment? result;
  Future<OrderAccountScope?>? analyzedScope;
  OrderAccountScope? account;

  Future<void> _analyze(
    MarketModelConnection config,
    MarketEvidence evidence,
  ) async {
    if (busy) return;
    ref.read(stagedMarketReviewProvider.notifier).state = null;
    setState(() {
      busy = true;
      error = null;
      result = null;
    });
    try {
      final clock = ref.read(orderClockProvider);
      final scope = ref.read(orderAccountScopeProvider.future);
      final connection = ref.read(marketModelConnectionProvider.future);
      if (!evidence.validAt(clock())) {
        throw const BusinessError('시장 자료의 유효 시간이 지났습니다. 자료를 다시 받으세요.');
      }
      final current = await scope.onError((_, _) => null);
      if (!mounted) return;
      if (!identical(
            connection,
            ref.read(marketModelConnectionProvider.future),
          ) ||
          !identical(scope, ref.read(orderAccountScopeProvider.future)) ||
          ref.read(marketEvidenceProvider).asData?.value.hash !=
              evidence.hash ||
          !evidence.validAt(clock())) {
        throw const BusinessError('분석 입력이 변경되었습니다. 현재 자료를 확인하세요.');
      }
      final answer = await ref
          .read(marketModelClientProvider)
          .analyze(config, evidence);
      if (!mounted) return;
      if (!identical(scope, ref.read(orderAccountScopeProvider.future)) ||
          !identical(
            connection,
            ref.read(marketModelConnectionProvider.future),
          ) ||
          ref.read(marketEvidenceProvider).asData?.value.hash !=
              evidence.hash ||
          !evidence.validAt(clock())) {
        throw const BusinessError('분석 중 계좌·자료·모델 또는 세션이 바뀌었습니다. 새 자료로 분석하세요.');
      }
      setState(() {
        result = answer;
        analyzedScope = scope;
        account = current;
      });
    } catch (e) {
      if (mounted) setState(() => error = _message(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _stage() {
    final a = result;
    final scope = ref.read(orderAccountScopeProvider.future);
    if (a == null ||
        a.abstained ||
        account == null ||
        !identical(scope, analyzedScope) ||
        ref.read(marketModelConnectionProvider).asData?.value?.identity !=
            a.connection ||
        ref.read(marketEvidenceProvider).asData?.value.hash !=
            a.evidence.hash ||
        !a.evidence.validAt(ref.read(orderClockProvider)())) {
      setState(() {
        result = null;
        error = '계좌·시장 자료·모델과 유효 시각을 확인한 뒤 다시 분석하세요.';
      });
      return;
    }
    ref.read(stagedMarketReviewProvider.notifier).state = ScopedMarketReview(
      a,
      account!.key,
      scope,
    );
    Navigator.of(context).pop();
  }

  void _refresh() {
    ref.read(stagedMarketReviewProvider.notifier).state = null;
    setState(() {
      result = null;
      error = null;
    });
    ref.invalidate(marketEvidenceProvider);
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(marketEvidenceProvider);
    final settings = ref.watch(marketModelConnectionProvider);
    final scope = ref.watch(orderAccountScopeProvider);
    final current = scope.asData?.value;
    final config = settings.asData?.value;
    final evidence = data.asData?.value;
    final fresh =
        evidence != null && ref.watch(marketEvidenceFreshProvider(evidence));
    final a = result;
    return Scaffold(
      appBar: AppBar(title: const Text('AI 시황 배분')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
          children: [
            Text(
              '지금 위험을 얼마나 쓸까요?',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            const Text(
              'AI가 공개 시장 자료를 읽고 위험 사용률과 전략별 점수를 제안합니다. 전략별 금액은 다음 화면에서 확인하고 승인합니다.',
            ),
            const Divider(height: 28),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(config?.model ?? '분석 모델 연결'),
              subtitle: Text(
                config?.endpoint.host ?? '한 번 설정하면 다음 분석에서도 사용할 수 있습니다.',
              ),
              trailing: const Icon(Icons.settings_outlined),
              onTap: busy || settings.isLoading
                  ? null
                  : () async {
                      final changed = await showDialog<bool>(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => _ConnectionDialog(existing: config),
                      );
                      if (mounted && changed == true) {
                        setState(() {
                          result = null;
                          error = null;
                        });
                      }
                    },
            ),
            if (settings.hasError)
              const Text('연결 정보를 읽을 수 없습니다. 모델 연결을 다시 설정하세요.'),
            if (current != null)
              Text(
                '검토 계좌 · ${current.broker.displayName} · ${current.environment == "live"
                    ? "실전"
                    : current.environment == "mock"
                    ? "모의"
                    : current.environment}',
              )
            else
              const Text('시장 분석을 볼 수 있습니다. 배분 제안을 담으려면 계좌 연결이 필요합니다.'),
            const Divider(height: 28),
            if (data.isLoading)
              const Column(
                children: [
                  LinearProgressIndicator(),
                  Text('거래소 종가와 공식 공표값을 확인하고 있습니다.'),
                ],
              ),
            if (data.hasError) Text(_message(data.error!)),
            if (evidence != null && !fresh)
              const Text('검토 기한이 지났습니다. 자료를 다시 받으세요.'),
            if (evidence != null) ...[
              Text(
                '최근 ${evidence.policy.lookback}거래일 · ${evidence.facts.length}개 시장 자료',
              ),
              Text(
                '수집 ${_et(evidence.capturedAt)} · 검토 기한 ${_et(evidence.expiresAt)}',
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('출처와 관측값 보기'),
                children: [
                  for (final f in evidence.facts)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(f.source),
                      subtitle: Text('${f.day} ET · ${_factValues(f)}'),
                    ),
                ],
              ),
            ],
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: busy || data.isLoading ? null : _refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('자료 다시 받기'),
              ),
            ),
            if (config != null && evidence != null)
              Text('${config.endpoint.host}에 공개 시장 수치·전략 원칙·설정 수수료율을 전송합니다.'),
            FilledButton(
              onPressed:
                  busy ||
                      config == null ||
                      evidence == null ||
                      data.isLoading ||
                      !fresh ||
                      data.hasError
                  ? null
                  : () => _analyze(config, evidence),
              child: Text(busy ? '시황 해석 중…' : '시황 분석하기'),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error!),
              ),
            if (a != null) ...[
              const Divider(height: 32),
              Text(
                a.abstained ? '판단 보류' : '위험 예산의 ${_pct(a.riskScale)} 사용 제안',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text('${a.model} · ${_et(a.evidence.capturedAt)} 자료'),
              const SizedBox(height: 8),
              Text(a.thesis),
              Text('다시 볼 조건 · ${a.invalidation}'),
              Text(
                '인용 자료 · ${a.evidence.facts.where((f) => a.citations.contains(f.id)).map((f) => f.source).join(", ")}',
              ),
              if (!a.abstained) ...[
                const SizedBox(height: 16),
                const Text(
                  '전략별 상대점수 · 0이면 배분에서 제외됩니다. 실제 비중은 기존 예산·변동성·가동 상태를 함께 반영합니다.',
                ),
                for (final s in a.evidence.policy.sleeves)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(s.label),
                    trailing: Text(a.scores[s.id]!.toStringAsFixed(2)),
                    subtitle: Text(
                      a.evidence.policy.seedVolatility.containsKey(s.id)
                          ? s.principle
                          : '위험 모델 미등록 · ${s.principle}',
                    ),
                  ),
                const Text(
                  '제안을 담은 뒤 큰루프의 ‘배분 결정’에서 목표 금액과 같은 종목의 합산 비중을 확인하세요.',
                ),
                FilledButton.tonal(
                  onPressed:
                      fresh &&
                          current != null &&
                          identical(
                            analyzedScope,
                            ref.read(orderAccountScopeProvider.future),
                          )
                      ? _stage
                      : null,
                  child: const Text('배분 제안에 담기'),
                ),
              ] else
                const Text('현재 배분을 유지합니다. 근거가 달라지면 다시 분석하세요.'),
            ],
          ],
        ),
      ),
    );
  }
}

String _factValues(MarketFact f) => f.values.entries
    .map(
      (e) => switch (e.key) {
        'return' => '기간 수익률 ${_pct(e.value)}',
        'annualVolatility' => '연환산 변동성 ${_pct(e.value)}',
        'drawdownFromWindowHigh' => '고점 대비 ${_pct(e.value)}',
        'trendEfficiency' => '추세 효율 ${e.value.toStringAsFixed(2)}',
        'commissionPerSide' => '편도 수수료 ${(100 * e.value).toStringAsFixed(3)}%',
        'sellLevy' => '매도 부담금 ${(100 * e.value).toStringAsFixed(4)}%',
        'roundTripBreakEven' =>
          '왕복 손익분기 상승률 약 ${(100 * e.value).toStringAsFixed(3)}%',
        'correlation' => '일간 수익률 상관계수 ${e.value.toStringAsFixed(2)}',
        'indexPoints' => '${e.value.toStringAsFixed(2)} pt',
        'ratePercent' => '${e.value.toStringAsFixed(2)}%',
        _ => '${e.key} ${e.value}',
      },
    )
    .join(' · ');

class _ConnectionDialog extends ConsumerStatefulWidget {
  const _ConnectionDialog({this.existing});
  final MarketModelConnection? existing;
  @override
  ConsumerState<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends ConsumerState<_ConnectionDialog> {
  late final address = TextEditingController(
    text: widget.existing?.endpoint.toString(),
  );
  late final model = TextEditingController(text: widget.existing?.model);
  final keyField = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    address.dispose();
    model.dispose();
    keyField.dispose();
    super.dispose();
  }

  Future<void> save({bool clear = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final store = ref.read(marketModelSettingsProvider);
      if (clear) {
        await store.clear();
      } else {
        final prior = widget.existing;
        final reuse =
            prior != null &&
            prior.endpoint.toString() == address.text.trim() &&
            keyField.text.isEmpty;
        await store.save(
          MarketModelConnection(
            address.text,
            model.text,
            reuse ? prior.apiKey : keyField.text,
          ),
        );
      }
      if (!mounted) return;
      ref.invalidate(marketModelConnectionProvider);
      ref.read(stagedMarketReviewProvider.notifier).state = null;
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = _message(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: const Text('분석 모델 연결'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Chat Completions와 JSON 응답을 지원하는 서비스의 전체 HTTPS 주소를 입력하세요.',
          ),
          TextField(
            controller: address,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '요청 주소',
              hintText: 'https://…/v1/chat/completions',
            ),
          ),
          TextField(
            controller: model,
            autocorrect: false,
            decoration: const InputDecoration(labelText: '모델 이름'),
          ),
          TextField(
            controller: keyField,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: '접근 키 (필요한 경우)',
              helperText: widget.existing == null
                  ? null
                  : '같은 주소는 저장된 키를 사용합니다.',
            ),
          ),
          if (error != null) Text(error!),
        ],
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: busy ? null : () => save(clear: true),
            child: const Text('연결 해제'),
          ),
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
        FilledButton(
          onPressed: busy ? null : () => save(),
          child: const Text('저장'),
        ),
      ],
    ),
  );
}
