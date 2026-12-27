import 'package:flutter/material.dart';

import '../operations/backtest_stats_card.dart';
import '../operations/paper_session_card.dart';
import '../operations/sweep_card.dart';
import '../theme/colors.dart';
import 'backtest_lab_card.dart';

/// 백테스트 랩·현행 설정 모의 성과·구성 스윕·페이퍼 세션을 함께 본다.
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
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: BacktestLabCard(),
          ),
          BacktestStatsCard(),
          SweepCard(),
          PaperSessionCard(),
        ],
      ),
    );
  }
}
