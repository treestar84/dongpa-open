import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/date_format.dart';
import '../core/time.dart';
import '../domain/dongpa/dongpa_sell_logic.dart';
import '../domain/dongpa/dongpa_types.dart';
import '../domain/nyse/nyse_calendar_store.dart';
import '../domain/orders/order_account_scope.dart';

const _key = 'dongpa_local_daytime_pre_approval_v2';

/// Before ET midnight, the Korean daytime plan may already refer to the next
/// US session. Never roll a holiday forward to a different order date.
String? reviewTradingDay(DateTime now, {required bool regular}) {
  final et = toEt(now);
  final date = regular ? et : now.toUtc().add(const Duration(hours: 9));
  final day = DateTime(date.year, date.month, date.day);
  if (day.year < 2024 ||
      day.isAfter(NyseCalendarStore.coverageEndDate) ||
      !isTradingDay(day, NyseCalendarStore.holidays)) {
    return null;
  }
  if (!regular &&
      (date.hour < 6 ||
          (dateDash(et) == dateDash(date) &&
              et.hour * 60 + et.minute >= 570))) {
    return null;
  }
  return dateDash(day);
}

/// A local reminder, never an authorization to trade. Account identifiers,
/// prices and balances are not serialized to preferences.
class DaytimePreApprovalRecord {
  const DaytimePreApprovalRecord({
    required this.planDigest,
    required this.tradingDay,
    required this.savedAt,
  });

  final String planDigest;
  final String tradingDay;
  final DateTime savedAt;

  bool matches(String digest, String day, DateTime now) =>
      tradingDay == day &&
      planDigest == digest &&
      !now.isBefore(savedAt) &&
      now.difference(savedAt) < const Duration(days: 1);

  Map<String, dynamic> toJson() => {
    'plan_digest': planDigest,
    'trading_day': tradingDay,
    'saved_at': savedAt.toUtc().toIso8601String(),
  };

  static DaytimePreApprovalRecord? tryFromJson(Map<String, dynamic> json) {
    final digest = json['plan_digest'], day = json['trading_day'];
    final raw = json['saved_at'];
    final savedAt = raw is String ? DateTime.tryParse(raw) : null;
    if (digest is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        day is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) ||
        savedAt == null ||
        !savedAt.isUtc ||
        reviewTradingDay(savedAt, regular: false) != day) {
      return null;
    }
    return DaytimePreApprovalRecord(
      planDigest: digest,
      tradingDay: day,
      savedAt: savedAt,
    );
  }
}

String? computeDongpaOrderLinesDigest(
  List<DongpaOrderLine> lines, {
  required OrderAccountScope? scope,
  required String? tradingDay,
  required double? referenceClose,
}) {
  if (scope == null ||
      scope.accountId.isEmpty ||
      scope.environment != 'live' ||
      tradingDay == null ||
      referenceClose == null ||
      !referenceClose.isFinite ||
      referenceClose <= 0 ||
      lines.isEmpty ||
      lines.any(
        (l) =>
            !l.price.isFinite ||
            l.qty <= 0 ||
            !const {'BUY_LOC', 'SELL_LOC', 'SELL_MOC'}.contains(l.orderType) ||
            (l.orderType != 'SELL_MOC' && l.price <= 0) ||
            (l.orderType == 'BUY_LOC' && l.sourceDate != tradingDay),
      )) {
    return null;
  }
  final canonical = jsonEncode([
    'dongpa_soxl',
    scope.key,
    tradingDay,
    referenceClose,
    for (final l in lines)
      [
        l.orderType,
        l.sourceDate,
        l.qty,
        l.price,
        l.reservationDate,
        l.stopLossDate,
      ],
  ]);
  return sha256.convert(utf8.encode(canonical)).toString();
}

class DaytimePreApprovalNotifier
    extends StateNotifier<DaytimePreApprovalRecord?> {
  DaytimePreApprovalNotifier() : super(null) {
    _pending = _load();
  }

  late Future<void> _pending;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (!mounted || raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        state = DaytimePreApprovalRecord.tryFromJson(decoded);
      }
    } catch (_) {
      // Corrupted or unavailable local storage must never produce a match.
    }
  }

  Future<bool> save({
    required String digest,
    required String tradingDay,
    required DateTime now,
  }) {
    final record = DaytimePreApprovalRecord(
      planDigest: digest,
      tradingDay: tradingDay,
      savedAt: now.toUtc(),
    );
    if (DaytimePreApprovalRecord.tryFromJson(record.toJson()) == null) {
      return Future.value(false);
    }
    return _write(record);
  }

  Future<bool> clear() => _write(null);

  // Serialize with the initial read so a slow read cannot resurrect a record
  // after the user clears it. Publish success only after storage confirms it.
  Future<bool> _write(DaytimePreApprovalRecord? next) {
    final op = _pending.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final ok = next == null
            ? await prefs.remove(_key)
            : await prefs.setString(_key, jsonEncode(next.toJson()));
        if (mounted && (ok || next == null)) state = next;
        return ok;
      } catch (_) {
        if (mounted) state = null;
        return false;
      }
    });
    _pending = op.then((_) {});
    return op;
  }
}

final daytimePreApprovalProvider =
    StateNotifierProvider<
      DaytimePreApprovalNotifier,
      DaytimePreApprovalRecord?
    >((ref) => DaytimePreApprovalNotifier());
