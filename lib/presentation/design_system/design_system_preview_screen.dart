import 'package:flutter/material.dart';

import '../theme/colors.dart';
import '../widgets/section_card.dart';
import '../widgets/status_chip.dart';
import 'ds_components.dart';
import 'ds_preview_parts.dart';
import 'ds_tokens.dart';

class DesignSystemPreviewScreen extends StatefulWidget {
  const DesignSystemPreviewScreen({super.key});

  @override
  State<DesignSystemPreviewScreen> createState() =>
      _DesignSystemPreviewScreenState();
}

class _DesignSystemPreviewScreenState extends State<DesignSystemPreviewScreen> {
  var _selectedTab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        toolbarHeight: 44,
        title: const Text('디자인 시스템 미리보기'),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppColors.border),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: DsSpacing.xxl),
        children: [
          _IntroCard(),
          _PaletteCard(),
          _ControlCard(
            selectedTab: _selectedTab,
            onTabChanged: (index) => setState(() => _selectedTab = index),
          ),
          _TradingCard(),
          _ExpandableCard(),
        ],
      ),
    );
  }
}

class _IntroCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'FOUNDATION',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const [
          Text('동파 트레이더 모바일 UI', style: DsTextStyles.pageTitle),
          SizedBox(height: DsSpacing.sm),
          Text(
            '현재 앱의 메인 화면 기준: 어두운 배경, 얇은 경계선, 작은 탭, 상태 색상, 촘촘한 정보 밀도를 하나의 기준으로 정리했습니다.',
            style: DsTextStyles.body,
          ),
        ],
      ),
    );
  }
}

class _PaletteCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'COLOR',
      child: Column(
        children: const [
          DsPreviewSwatch(
            label: '배경',
            value: 'Background',
            color: AppColors.background,
          ),
          DsPreviewSwatch(
            label: '카드',
            value: 'Card',
            color: AppColors.cardBackground,
          ),
          DsPreviewSwatch(
            label: '입력',
            value: 'Surface Variant',
            color: AppColors.surfaceVariant,
          ),
          DsPreviewSwatch(
            label: '상승',
            value: 'Market Up',
            color: AppColors.marketUp,
          ),
          DsPreviewSwatch(
            label: '하락',
            value: 'Market Down',
            color: AppColors.marketDown,
          ),
          DsPreviewSwatch(
            label: '정상',
            value: 'Positive',
            color: AppColors.positive,
          ),
          DsPreviewSwatch(
            label: '경고',
            value: 'Warning',
            color: AppColors.warning,
          ),
        ],
      ),
    );
  }
}

class _ControlCard extends StatelessWidget {
  const _ControlCard({required this.selectedTab, required this.onTabChanged});

  final int selectedTab;
  final ValueChanged<int> onTabChanged;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'CONTROLS',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DsSegmentedTabs(
            items: const ['오늘', '지표', '전략'],
            selectedIndex: selectedTab,
            onChanged: onTabChanged,
          ),
          const SizedBox(height: DsSpacing.md),
          Row(
            children: [
              Expanded(
                child: DsButton(
                  label: '저장',
                  icon: Icons.check,
                  onPressed: () {},
                ),
              ),
              const SizedBox(width: DsSpacing.sm),
              Expanded(
                child: DsButton(
                  label: '검증',
                  icon: Icons.route,
                  tone: DsButtonTone.secondary,
                  onPressed: () {},
                ),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.md),
          const DsInput(
            label: '주문 기준가',
            hint: '예: 45.20',
            keyboardType: TextInputType.number,
            suffixIcon: Icon(Icons.attach_money, size: 18),
          ),
        ],
      ),
    );
  }
}

class _TradingCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'TRADING STATE',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              StatusChip(label: '운용 ON', status: ChipStatus.ok),
              SizedBox(width: DsSpacing.sm),
              StatusChip(label: '미장 대기', status: ChipStatus.warn),
            ],
          ),
          const SizedBox(height: DsSpacing.md),
          Row(
            children: const [
              Expanded(
                child: DsMetricTile(
                  label: 'SOXL 현재가',
                  value: r'$45.18',
                  accent: AppColors.marketUp,
                ),
              ),
              SizedBox(width: DsSpacing.sm),
              Expanded(
                child: DsMetricTile(
                  label: '평가손익',
                  value: '+3.42%',
                  accent: AppColors.positive,
                ),
              ),
            ],
          ),
          const SizedBox(height: DsSpacing.md),
          const Text(
            '주문 후보 2개 · 보유 10주 · 기준일 2026-06-09',
            style: DsTextStyles.body,
          ),
        ],
      ),
    );
  }
}

class _ExpandableCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'EXPANDABLE',
      child: DsExpandable(
        title: '전체 주문/경고 출력',
        subtitle: '접힌 상태는 요약, 펼치면 기존 출력 전체를 표시합니다.',
        children: const [
          DsPreviewAuditRow(label: 'SELL LOC', value: r'10주 · $48.10'),
          DsPreviewAuditRow(label: 'STOP LOSS', value: '트리거 없음'),
          DsPreviewAuditRow(label: 'BROKER', value: '모의투자 연결 정상'),
        ],
      ),
    );
  }
}
