import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/dongpa_close_provider.dart';
import '../widgets/section_card.dart';

class DongpaCloseCard extends ConsumerWidget {
  const DongpaCloseCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(dongpaCloseControllerProvider);
    final controller = ref.read(dongpaCloseControllerProvider.notifier);
    return SectionCard(
      title: '비용 API · 실제 일말 자동 확정',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '시작하면 장 마감 후 비용 API와 계좌를 조회하고, 모든 증거가 일치하는 날의 실제 원장을 자동 확정합니다. 주문·취소·출금은 하지 않습니다.',
          ),
          Text(view.running ? '앱 실행 중 5분마다 확인 중' : '자동 확인 정지'),
          Text(view.message),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: view.running ? null : () => controller.start(),
                child: const Text('일말 자동 확인 시작'),
              ),
              OutlinedButton(
                onPressed: view.running
                    ? null
                    : () => controller.start(repeat: false),
                child: const Text('한 번 조회·정산'),
              ),
              TextButton(
                onPressed: view.running ? controller.stop : null,
                child: const Text('정지'),
              ),
            ],
          ),
          const Text(
            '비용 미게시·비용 연결이 모호한 거래·부분 체결·종료 불명·외부 거래는 보류합니다. 이력이 불완전한 투자금 갱신은 사람이 확인합니다. 화면 이동 중에도 유지됩니다. 백그라운드·재시작 시 정지합니다.',
          ),
        ],
      ),
    );
  }
}
