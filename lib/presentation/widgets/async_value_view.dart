import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error.dart';
import 'error_banner.dart';

class AsyncValueView<T> extends StatelessWidget {
  const AsyncValueView({
    super.key,
    required this.value,
    required this.data,
    this.loading,
    this.skipLoadingOnReload = true,
    this.onRetry,
  });

  final AsyncValue<T> value;
  final Widget Function(T) data;
  final Widget? loading;
  final bool skipLoadingOnReload;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnReload: skipLoadingOnReload,
      data: data,
      loading: () =>
          loading ?? const Center(child: CircularProgressIndicator()),
      error: (e, st) => ErrorBanner(
        message: e is AppError ? e.message : '데이터를 불러오지 못했습니다',
        onRetry: onRetry,
      ),
    );
  }
}
