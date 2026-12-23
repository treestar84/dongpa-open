import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/trading_date.dart';
import '../../providers/broker_provider.dart';
import '../../providers/broker_verification_provider.dart';

class BrokerVerificationPage extends ConsumerStatefulWidget {
  const BrokerVerificationPage({super.key});
  @override
  ConsumerState<BrokerVerificationPage> createState() =>
      _BrokerVerificationPageState();
}

class _BrokerVerificationPageState
    extends ConsumerState<BrokerVerificationPage> {
  final _date = TextEditingController();
  String? _error;
  @override
  void initState() {
    super.initState();
    _date.text = ref.read(brokerVerificationDateProvider) ?? '';
  }

  @override
  void dispose() {
    _date.dispose();
    super.dispose();
  }

  Future<void> _start(bool repeat) async {
    try {
      final date = _date.text.trim();
      if (date.isNotEmpty) parseTradingDate(date);
      ref.read(brokerVerificationDateProvider.notifier).state = date.isEmpty
          ? null
          : date;
      setState(() => _error = null);
      await ref
          .read(brokerVerificationControllerProvider.notifier)
          .start(repeat: repeat);
    } catch (_) {
      if (mounted) setState(() => _error = '뉴욕 거래일을 YYYYMMDD 형식으로 입력하세요.');
    } finally {
      if (mounted) ref.invalidate(operationAuditEventsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(brokerVerificationControllerProvider);
    final account = ref.watch(orderAccountScopeProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('주문 없는 조회 검증 · 운용 로그')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            account == null
                ? '계좌 연결 설정이 필요합니다. 설정에서 KIS/키움 연결을 확인하세요.'
                : '${account.broker.name.toUpperCase()} · ${account.environment == 'live' ? '실전 조회' : '모의 계좌 (실제 비용 검증 불가)'}',
          ),
          const Text(
            '연결된 계좌의 체결·미체결·잔액·SOXL 비용과 종료 증거, KIS 예약번호·실제 주문 연결을 조회해 기기에 저장합니다. 주문·취소·출금과 일말 원장 확정은 하지 않습니다. 외부 거래와 미확인 예약은 매수 보류/HALT에 반영됩니다.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _date,
            enabled: !view.running && !view.busy,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '뉴욕 거래일 (YYYYMMDD)',
              helperText: '최근 30일 · 비우면 매번 최근 마감일 확인',
            ),
          ),
          if (_error != null) Text(_error!),
          const SizedBox(height: 12),
          Text(view.running ? '조회 검증 실행 중 · 5분 간격' : '조회 검증 정지'),
          Text(view.message),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed:
                    view.running || view.busy || account?.environment != 'live'
                    ? null
                    : () => _start(false),
                child: const Text('한 번 조회 검증'),
              ),
              OutlinedButton(
                onPressed:
                    view.running || view.busy || account?.environment != 'live'
                    ? null
                    : () => _start(true),
                child: const Text('연속 조회 검증 시작'),
              ),
              TextButton(
                onPressed: !view.running
                    ? null
                    : () async {
                        final controller = ref.read(
                          brokerVerificationControllerProvider.notifier,
                        );
                        controller.stop();
                        await controller.auditPending;
                        if (mounted) {
                          ref.invalidate(operationAuditEventsProvider);
                        }
                      },
                child: const Text('검증 중지'),
              ),
            ],
          ),
          const Text(
            '미확인·조회 오류 시 중단합니다. 화면 이동은 유지되지만 화면 잠금·백그라운드·재시작 후에는 직접 다시 시작해야 합니다. 과거 체결과 현재 잔액만으로 과거 일말 잔액을 증명할 수 없습니다.',
          ),
          const Divider(height: 32),
          const OperationAuditPanel(),
        ],
      ),
    );
  }
}

class OperationAuditPanel extends ConsumerWidget {
  const OperationAuditPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(operationAuditEventsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '기기에 저장된 운용 로그',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const Text(
          '현재 계좌 최근 100건 표시 · 전체 계좌 합산 최근 100,000건 보관. 시작 후 종료 기록이 없으면 중단 가능성을 확인하세요. 로그는 실제 원장·비용 증거를 대신하지 않습니다.',
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => ref.invalidate(operationAuditEventsProvider),
              child: const Text('로그 새로고침'),
            ),
            TextButton(
              onPressed: () async {
                try {
                  final path = await ref
                      .read(operationAuditStoreProvider)
                      .exportFile();
                  await Share.shareXFiles([XFile(path)]);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          '계좌번호·주문번호·잔액·원시 응답을 제외한 로그 요약 파일을 준비했습니다.',
                        ),
                      ),
                    );
                  }
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('로그 파일을 준비하지 못했습니다. 저장 상태를 확인하세요.'),
                      ),
                    );
                  }
                }
              },
              child: const Text('로그 요약 파일 내보내기'),
            ),
          ],
        ),
        events.when(
          loading: () => const Text('로그를 읽는 중…'),
          error: (_, _) => const Text('운용 로그를 읽지 못했습니다. 새로고침하거나 저장 공간을 확인하세요.'),
          data: (rows) => rows.isEmpty
              ? const Text('저장된 운용 로그가 없습니다.')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final r in rows)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: SelectableText(
                          '${DateTime.parse(r['at'] as String).toLocal()}\n${_label(r['stage'])} · ${_label(r['event'])}${r['failure'] == null ? '' : ' · ${_label(r['failure'])}'}'
                          '${r['trading_date'] == null ? '' : '\n거래일 ${r['trading_date']}'}${r['row_count'] == null ? '' : ' · ${r['row_count']}건'}${r['elapsed_ms'] == null ? '' : ' · ${r['elapsed_ms']}ms'}',
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

String _label(Object? code) =>
    const {
      'closeSession': '일말 확인 세션',
      'orderSession': '자동 주문 세션',
      'verificationSession': '조회 검증 세션',
      'closeTick': '일말 확인 실행',
      'orderTick': '자동 주문 실행',
      'verificationTick': '조회 검증 실행',
      'costs': '비용 조회',
      'outcomes': '종료 증거 조회',
      'fills': '거래일 체결 조회',
      'reconciliation': '현재 계좌 대사',
      'costMatching': '체결·비용 연결',
      'verificationEvidence': '조회 증거 보존',
      'costEvidence': '비용 증거 보존',
      'settlementPreview': '일말 원장 미리 대조',
      'settlement': '일말 확정',
      'costRecheck': '확정 비용 재검증',
      'started': '시작',
      'succeeded': '완료',
      'failed': '실패',
      'stopped': '사용자/오류 중지',
      'disposed': '앱·계좌·설정 변경 중지',
      'background': '백그라운드 중지',
      'completed': '1회 실행 종료',
      'cancelled': '취소',
      'orderResultUnknown': '주문 결과 불명 · 재전송 금지',
      'network': '네트워크 오류',
      'authentication': '인증 오류',
      'broker': '증권사 API 오류',
      'contract': '응답 형식·계약 확인 필요',
      'storage': '저장 실패',
      'review': '조건 미충족·사람 확인 필요',
      'unexpected': '예상 밖 오류',
    }[code] ??
    '알 수 없는 기록';
