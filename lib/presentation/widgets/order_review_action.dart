import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error.dart';
import '../../domain/broker/broker_types.dart';
import '../../domain/orders/manual_order_approval.dart';
import '../../providers/broker_provider.dart';
import '../theme/colors.dart';

// A manual order can wait for a funding query, transaction or rate limiter
// after the dialog closes. A resume must not revive a prior confirmation.
final _manualSession = Provider<_ManualSession>((ref) {
  final session = _ManualSession();
  WidgetsBinding.instance.addObserver(session);
  ref.onDispose(() {
    session.generation++;
    WidgetsBinding.instance.removeObserver(session);
  });
  return session;
});

class _ManualSession with WidgetsBindingObserver {
  int generation = 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) generation++;
  }
}

VoidCallback captureManualSession(WidgetRef ref) {
  final session = ref.read(_manualSession);
  final generation = session.generation;
  return () {
    if (generation != session.generation ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      throw const BusinessError('앱 사용이 중단되어 주문 승인이 만료되었습니다. 내역을 확인하세요.');
    }
  };
}

/// Only an uninterrupted,
/// current review may return true. The journal separately enforces approval
/// validity after the tap. This widget has no submit or cancel capability.
class OrderReviewAction extends ConsumerStatefulWidget {
  const OrderReviewAction({
    super.key,
    required this.label,
    required this.gateway,
    this.color,
    this.blockReason,
  });

  final String label;
  final BrokerAccountRepository gateway;
  final Color? color;
  final String? blockReason;

  @override
  ConsumerState<OrderReviewAction> createState() => _OrderReviewActionState();
}

class _OrderReviewActionState extends ConsumerState<OrderReviewAction>
    with WidgetsBindingObserver {
  late final DateTime _openedAt;
  late final Timer _expiry;
  String? _revoked;

  @override
  void initState() {
    super.initState();
    _openedAt = ref.read(orderClockProvider)();
    _expiry = Timer(ManualOrderApproval.validity, () => _revoke('확인 시간 만료'));
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _revoke('앱 사용 중단');
  }

  void _revoke(String reason) {
    if (_revoked == null && mounted) setState(() => _revoked = reason);
  }

  @override
  void dispose() {
    _expiry.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = orderSubmissionRepositoryProvider('dongpa_soxl');
    final route = ref.watch(provider);
    if (route.isLoading || !identical(route.asData?.value, widget.gateway)) {
      _revoked ??= '계좌 또는 운용 모드 변경';
    }
    _revoked ??= widget.blockReason;
    if (_revoked case final reason?) {
      return Semantics(
        liveRegion: true,
        child: Text(
          '$reason · 전송하지 않았습니다. 닫고 다시 확인하세요.',
          style: const TextStyle(color: AppColors.focusAmber, height: 1.45),
        ),
      );
    }
    return FilledButton(
      onPressed: () {
        final age = ref.read(orderClockProvider)().difference(_openedAt);
        if (age.isNegative || age >= ManualOrderApproval.validity) {
          _revoke('확인 시간 만료');
          return;
        }
        final current = ref.read(provider);
        if (current.isLoading ||
            !identical(current.asData?.value, widget.gateway)) {
          _revoke('계좌 또는 운용 모드 변경');
          return;
        }
        Navigator.pop(context, true);
      },
      style: FilledButton.styleFrom(
        backgroundColor: widget.color,
        foregroundColor: widget.color == null ? null : Colors.black,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        minimumSize: const Size(48, 48),
      ),
      child: Text(widget.label, textAlign: TextAlign.center),
    );
  }
}
