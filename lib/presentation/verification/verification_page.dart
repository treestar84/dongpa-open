import 'package:flutter/material.dart';

import '../operations/backtest_stats_card.dart';
import '../operations/paper_session_card.dart';
import '../operations/sweep_card.dart';
import '../theme/colors.dart';
import 'backtest_lab_card.dart';

/// 검증·시뮬레이션 전용 페이지. 성과 통계·구성 스윕·페이퍼 세션 카드 3개를 한
/// 곳에 모아 호스팅한다(전략 탭 각 섹션에서 이동). 계산·운용에는 무영향이며
/// 순수 UI 재배치다 — 각 카드는 이미 독립 PageStorage 버킷과 자체 접힘 조건
/// (성과 통계: 트레이드 0건, 페이퍼: paper_enabled)을 갖고 있어 그대로 나열한다.
class VerificationPage extends StatelessWidget {
  const VerificationPage({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(builder: (_) => const VerificationPage());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('검증·시뮬레이션'),
        backgroundColor: AppColors.background,
      ),
      body: ListView(
        key: const PageStorageKey('verification-page-list'),
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 40),
        children: const [
          BacktestLabCard(),
          BacktestStatsCard(),
          SweepCard(),
          PaperSessionCard(),
        ],
      ),
    );
  }
}
