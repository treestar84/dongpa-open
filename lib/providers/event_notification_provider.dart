// 이벤트 구동 즉시 알림 3종의 부수효과 훅. [unknownOrderResolutionProvider]
// ([orders_provider.dart])와 동일한 패턴 — 순수 판정은 각 도메인 함수에
// 맡기고, 여기서는 "설정 토글 확인 → 신호 관찰 → 중복 없이 1회 발송"만
// 담당한다. report-only: 어떤 자동 행동도 하지 않고 알림만 보낸다.
//
// 각 훅은 앱 루트에서 1회 watch되어야 동작한다(app.dart의
// _NotificationScheduleSync 같은 기존 루트 훅 패턴을 따른다).

import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/notifications/notification_navigation.dart';
import 'broker_provider.dart';

import '../data/account/resolve_unknown_orders.dart';
import '../data/notifications/notification_scheduler.dart';
import 'dongpa_provider.dart';
import 'orders_provider.dart';
import '../domain/orders/order_lifecycle.dart';
import 'notification_provider.dart';
import 'protection_provider.dart';

/// 마지막으로 발송한 보호 장치 알림의 signature(잠금 해제 시 null로
/// 리셋). 세션 메모리 — 영속하지 않으므로 앱 재시작 후에는 같은 잠금이
/// 다시 발송될 수 있다(과잉 방지보다 재확인이 안전한 쪽 — 의도된 동작).
final protectionAlertSignatureProvider = StateProvider<String?>((_) => null);

/// 마지막으로 발송한 시세 stale 알림의 구간 signature(정상화 시 null로
/// 리셋 — 다음 stale 구간에서 다시 발송되도록).
final priceStaleAlertSignatureProvider = StateProvider<String?>((_) => null);

/// 서킷브레이커 등 보호 장치가 null(무잠금)→non-null(잠금)로 전이할 때
/// verdict.reason으로 즉시 알림을 보낸다. 같은 verdict(같은 sourceId·
/// reason·lockedUntil)가 유지되는 동안은 재발송하지 않는다.
final protectionAlertHookProvider = FutureProvider.autoDispose<void>((
  ref,
) async {
  final settings = await ref.watch(notificationSettingsProvider.future);
  if (!settings.enabled || !settings.protectionAlert) return;

  final verdict = await ref.watch(activeProtectionLockProvider.future);
  final signatureNotifier = ref.read(protectionAlertSignatureProvider.notifier);

  if (verdict == null) {
    if (signatureNotifier.state != null) signatureNotifier.state = null;
    return;
  }

  final signature =
      '${verdict.sourceId}|${verdict.reason}|${verdict.lockedUntil}';
  if (signatureNotifier.state == signature) return;
  signatureNotifier.state = signature;

  await ref
      .read(notificationSchedulerProvider)
      .showEventNotification(
        kind: DongpaNotificationKind.protectionTriggered,
        title: DongpaNotificationKind.protectionTriggered.title,
        body: verdict.reason ?? DongpaNotificationKind.protectionTriggered.body,
        eventKey: signature,
      );
});

final _resolutionDeliveryProvider = Provider((_) => _ResolutionDelivery());

/// A refresh and a resume can finish together. Publish each committed order
/// version once per account and keep the receipt after a process restart.
class _ResolutionDelivery {
  Future<void> _tail = Future.value();
  Future<void> send(
    String scope,
    List<TrackedOrder> orders,
    DongpaNotificationScheduler scheduler,
  ) {
    final next = _tail.then((_) => _send(scope, orders, scheduler));
    _tail = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }

  Future<void> _send(
    String scope,
    List<TrackedOrder> orders,
    DongpaNotificationScheduler scheduler,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'order-resolution-receipts-$scope';
    final sent = (prefs.getStringList(key) ?? []).toSet();
    final changes =
        <({String id, String signature, OrderPhase phase, String note})>[];
    for (final order in orders) {
      final event = order.history
          .where((h) => h.note?.startsWith(resolutionNotePrefix) ?? false)
          .lastOrNull;
      if (event == null) continue;
      final signature = sha256
          .convert(
            utf8.encode(
              jsonEncode([
                order.id,
                event.at.toUtc().toIso8601String(),
                event.note,
              ]),
            ),
          )
          .toString();
      if (!sent.contains(signature)) {
        changes.add((
          id: order.id,
          signature: signature,
          phase: event.to,
          note: event.note!,
        ));
      }
    }
    for (var offset = 0; offset < changes.length; offset += 32) {
      final batch = changes.skip(offset).take(32).toList();
      final filled = batch.where((e) => e.phase == OrderPhase.filled).length;
      final partial = batch
          .where((e) => e.phase == OrderPhase.partiallyFilled)
          .length;
      final pending = batch
          .where(
            (e) =>
                e.phase == OrderPhase.submitted &&
                e.note.startsWith('$resolutionNotePrefix 미체결 확인'),
          )
          .length;
      final payload = resolutionPayload(scope, batch.map((e) => e.id).toList());
      final delivered = await scheduler.showEventNotification(
        kind: DongpaNotificationKind.orderResolution,
        title: DongpaNotificationKind.orderResolution.title,
        body:
            '체결 $filled건 · 부분체결 $partial건 · 미체결 $pending건 · 확인 필요 ${batch.length - filled - partial - pending}건',
        eventKey: '$scope-${batch.map((e) => e.signature).join()}',
        resolutionRoute: payload,
      );
      if (!delivered) return;
      sent.addAll(batch.map((e) => e.signature));
      if (!await prefs.setStringList(key, sent.toList())) {
        throw StateError('주문 알림 전달 기록을 저장하지 못했습니다.');
      }
    }
  }
}

final orderResolutionAlertHookProvider = FutureProvider.autoDispose<void>((
  ref,
) async {
  final settings = await ref.watch(notificationSettingsProvider.future);
  if (!settings.enabled || !settings.orderResolutionAlert) return;
  final account = ref.watch(orderAccountScopeProvider.future);
  final journal = ref.watch(trackedOrdersProvider.future);
  final scheduler = ref.watch(notificationSchedulerProvider);
  final delivery = ref.watch(_resolutionDeliveryProvider);
  final scope = await account;
  if (scope != null) {
    await delivery.send(notificationScope(scope.key), await journal, scheduler);
  }
});

/// 동파 가격 데이터가 stale로 판정되면 해당 stale 구간에 1회만 알림을
/// 보낸다(정상화되면 signature를 리셋해 다음 stale 구간에서 다시
/// 발송되도록 한다).
final priceStaleAlertHookProvider = FutureProvider.autoDispose<void>((
  ref,
) async {
  final settings = await ref.watch(notificationSettingsProvider.future);
  if (!settings.enabled || !settings.priceStaleAlert) return;

  final health = await ref.watch(dongpaDataHealthProvider.future);
  final signatureNotifier = ref.read(priceStaleAlertSignatureProvider.notifier);

  if (!health.isPriceStale) {
    if (signatureNotifier.state != null) signatureNotifier.state = null;
    return;
  }

  final signature = health.expectedLastTradingDay.toIso8601String();
  if (signatureNotifier.state == signature) return;
  signatureNotifier.state = signature;

  await ref
      .read(notificationSchedulerProvider)
      .showEventNotification(
        kind: DongpaNotificationKind.priceStale,
        title: DongpaNotificationKind.priceStale.title,
        body:
            '최근 가격 데이터가 ${health.staleDays}거래일 지연되었습니다(마지막: ${health.lastPriceDate?.toIso8601String().split('T').first ?? '없음'}).',
        eventKey: signature,
      );
});
