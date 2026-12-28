import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/orders/cancellation_journal.dart';
import '../../core/broker_fields.dart';
import '../../domain/broker/broker_types.dart';
import '../../providers/broker_provider.dart';

final _remainingProvider = FutureProvider.autoDispose
    .family<String, (BrokerAccountRepository, CancelOrderKey)>((
      ref,
      request,
    ) async {
      final (repo, key) = request;
      final orders = await repo.getPendingOrders();
      final matches = orders.where((o) => cancelOrderKey(o) == key);
      if (matches.isEmpty) return '미체결 목록에 없습니다. 최종 체결·취소 여부는 증권사 내역에서 확인하세요.';
      final row = matches.singleOrNull;
      final qty = exactShares(row?.remainingQty);
      final original = exactShares(row?.qty);
      if (qty == null || original == null || qty > original) {
        return '잔여 수량을 확인할 수 없습니다.';
      }
      return '현재 미체결 $qty주';
    });

Future<void> showCancelStatus(
  BuildContext context,
  BrokerAccountRepository origin,
  CancelOrderKey order, {
  String? receipt,
}) => showDialog<void>(
  context: context,
  builder: (context) => Consumer(
    builder: (context, ref, _) {
      final active = ref.watch(activeBrokerRepositoryProvider);
      final same =
          !active.isLoading &&
          !active.hasError &&
          identical(active.asData?.value, origin);
      final query = _remainingProvider((origin, order));
      final pending = same ? ref.watch(query) : null;
      final journal = same && !origin.isMock
          ? ref.watch(cancelAttemptProvider(order))
          : null;
      final session = same
          ? ref.watch(sessionCancelAttemptProvider((origin, order)))
          : null;
      final checking = journal?.isLoading == true || journal?.hasError == true;
      final persisted = checking ? null : journal?.asData?.value?['receipt'];
      final number =
          persisted ?? session?.receipt ?? (checking ? null : receipt);
      return AlertDialog(
        title: const Text('취소 결과 확인'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!same)
              const Text('조회할 계좌를 다시 확인하세요.')
            else ...[
              Text(
                '${origin.brokerId.shortName} · ${origin.isMock ? "모의" : "실전"} · ${maskedBrokerAccount(origin.accountNo)}',
              ),
              Text(
                '${order.date ?? "거래일 미확인"} · ${order.symbol} · 원주문 ${order.orderNo}',
              ),
              Text(number == null ? '취소 접수번호 미확인' : '취소 접수번호 $number'),
              if (!origin.isMock &&
                  persisted == null &&
                  session?.receipt != null)
                const Text('기기 저장 미확인 · 이번 세션에 받은 번호입니다. 증권사 내역과 대조하세요.'),
              if (persisted == null && session?.releaseFailed == true)
                const Text('취소 요청이 접수되지 않았습니다. 기기 기록 해제 미확인으로 다시 제출할 수 없습니다.'),
              if (journal?.hasError == true) const Text('기기 취소 기록 조회 실패'),
              const SizedBox(height: 8),
              pending!.when(
                skipLoadingOnRefresh: false,
                skipLoadingOnReload: false,
                data: (message) => Text(message),
                loading: () => const Text('잔여 수량 조회 중…'),
                error: (_, _) => const Text('잔여 수량 조회 실패 · 다시 조회하세요.'),
              ),
            ],
          ],
        ),
        actions: [
          if (same)
            TextButton(
              onPressed: pending!.isLoading
                  ? null
                  : () {
                      ref.invalidate(query);
                      if (!origin.isMock) {
                        ref.invalidate(cancelAttemptProvider(order));
                      }
                    },
              child: const Text('다시 조회'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
        ],
      );
    },
  ),
);
