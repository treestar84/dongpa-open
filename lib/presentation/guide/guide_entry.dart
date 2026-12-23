import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shell/nav_state.dart';
import 'operating_guide_steps.dart';

const operatingGuidePath = '/today/guide';

class GuideHomeHeading extends ConsumerWidget {
  const GuideHomeHeading({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(operatingGuideProgressProvider);
    final label = switch (progress) {
      GuideProgress(intro: != null) => '사용법 이어보기',
      GuideProgress(step: != null) => '가이드 이어보기',
      GuideProgress(finished: true) => '일상 운용 순서',
      _ => '처음 사용법',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.start,
        children: [
          Text('오늘 확인할 일', style: Theme.of(context).textTheme.headlineMedium),
          TextButton.icon(
            key: const ValueKey('operating-guide-entry'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: const Icon(Icons.menu_book_outlined, size: 20),
            label: Text(label),
            onPressed: () {
              if (!progress.hasPosition) {
                ref.read(operatingGuideProgressProvider.notifier).state =
                    progress.atIntro(EasyGuideStep.today);
              }
              context.go(operatingGuidePath);
            },
          ),
        ],
      ),
    );
  }
}
