import '../../providers/broker_verification_provider.dart';
import '../../data/operations/operation_audit_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/dongpa_close_provider.dart';
import '../../providers/dongpa_automation_provider.dart';

/// App lifetime, not a tab/card lifetime. No automatic start on resume.
class DongpaSessionHost extends ConsumerStatefulWidget {
  const DongpaSessionHost({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<DongpaSessionHost> createState() => _DongpaSessionHostState();
}

class _DongpaSessionHostState extends ConsumerState<DongpaSessionHost>
    with WidgetsBindingObserver {
  DongpaCloseController? _close;
  DongpaCloseController? _verification;
  DongpaAutomationController? _orders;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      ref.read(dongpaRecoveryStopEpochProvider.notifier).state++;
      _verification?.stop(reason: OperationEvent.background);
      _close?.stop(reason: OperationEvent.background);
      _orders?.stop(reason: OperationEvent.background);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _verification?.stop(notify: false, reason: OperationEvent.disposed);
    _close?.stop(notify: false, reason: OperationEvent.disposed);
    _orders?.stop(notify: false, reason: OperationEvent.disposed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _verification = ref.watch(brokerVerificationControllerProvider.notifier);
    final verification = ref.watch(brokerVerificationControllerProvider);
    _close = ref.watch(dongpaCloseControllerProvider.notifier);
    _orders = ref.watch(dongpaAutomationProvider.notifier);
    final close = ref.watch(dongpaCloseControllerProvider);
    final orders = ref.watch(dongpaAutomationProvider);
    return Column(
      children: [
        if (close.running || orders.running || verification.running)
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        orders.running
                            ? '동파 자동 주문 세션 실행 중'
                            : verification.running
                            ? '주문 없는 조회 검증 중'
                            : '동파 비용·일말 확인 중',
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        ref
                            .read(dongpaRecoveryStopEpochProvider.notifier)
                            .state++;
                        _verification?.stop();
                        _close?.stop();
                        _orders?.stop();
                      },
                      child: const Text('세션 모두 중지'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          key: const ValueKey('dongpa-session-content'),
          child: widget.child,
        ),
      ],
    );
  }
}
