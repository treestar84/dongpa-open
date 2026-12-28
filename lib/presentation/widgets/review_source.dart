import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/broker_provider.dart';
import 'review_controls.dart';

class ReviewNotice extends StatelessWidget {
  const ReviewNotice(
    this.message, {
    super.key,
    this.retry,
    this.loading = false,
  });

  final String message;
  final VoidCallback? retry;
  final bool loading;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (loading) const LinearProgressIndicator(),
        ReviewHint(message, warning: retry != null),
        if (retry != null)
          TextButton(onPressed: retry, child: const Text('다시 시도')),
      ],
    ),
  );
}

/// A cached AsyncData may also represent a pending refresh. Nothing below
/// this gate is mounted until the persisted choice matches the active broker.
class ConfirmedReview extends ConsumerWidget {
  const ConfirmedReview({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(selectedBrokerProvider);
    final confirmed = ref.watch(confirmedBrokerProvider);
    if (confirmed.isLoading) {
      return const ReviewNotice('증권사 확인 중', loading: true);
    }
    if (confirmed.hasError || confirmed.asData?.value != active) {
      return ReviewNotice(
        '설정에서 증권사를 다시 선택한 뒤 확인하세요.',
        retry: () => ref.invalidate(confirmedBrokerProvider),
      );
    }
    return KeyedSubtree(key: ValueKey(active), child: child);
  }
}
