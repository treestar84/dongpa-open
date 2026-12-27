import 'package:flutter/material.dart';

import '../theme/colors.dart';
import '../widgets/korean_text.dart';
import 'operating_guide_steps.dart';

class EasyStartGuide extends StatelessWidget {
  const EasyStartGuide({
    super.key,
    required this.page,
    required this.onOpen,
    required this.onNext,
    required this.onPrevious,
    required this.onDetails,
    required this.detailsLabel,
  });

  final EasyGuideStep page;
  final VoidCallback onOpen, onNext, onDetails;
  final VoidCallback? onPrevious;
  final String detailsLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = EasyGuideStep.values.length;
    final position = page.index + 1;
    final path = page.target.path;
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$position / $count  ·  ${page.when}',
            semanticsLabel: '$count단계 중 $position단계, ${page.when}',
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: position / count,
              backgroundColor: AppColors.surfaceVariant,
            ),
          ),
          const SizedBox(height: 28),
          Semantics(
            header: true,
            liveRegion: true,
            child: KoreanText(
              page.title,
              style: theme.textTheme.headlineMedium,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            page.instruction,
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
          ),
          const SizedBox(height: 20),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  key: const ValueKey('easy-guide-open'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  leading: Icon(
                    page == EasyGuideStep.today
                        ? Icons.today_outlined
                        : Icons.account_balance_wallet_outlined,
                  ),
                  title: Text(
                    preventKoreanOrphanWrap(path),
                    semanticsLabel: '$path 열기',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onOpen,
                ),
                if (page == EasyGuideStep.orders) ...[
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '예시 · 3주를 주문한 경우',
                          style: theme.textTheme.labelLarge,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '2주 체결 · 1주 미체결',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        const Text('2주는 거래됐고, 1주는 아직 기다리는 중이에요.'),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('easy-guide-next'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onNext,
            child: Text(page == EasyGuideStep.balance ? '오늘로 가기' : '다음'),
          ),
          const SizedBox(height: 8),
          OverflowBar(
            alignment: onPrevious == null
                ? MainAxisAlignment.center
                : MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.center,
            children: [
              if (onPrevious != null)
                TextButton(onPressed: onPrevious, child: const Text('이전')),
              TextButton(onPressed: onDetails, child: Text(detailsLabel)),
            ],
          ),
        ],
      ),
    );
  }
}
