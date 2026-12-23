import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../presentation/theme/colors.dart';

/// 매수·매도 색상 표기 방식.
/// - [korean]: 국내 증권사(한투·키움·토스) 표준 — 매수 빨강/코랄, 매도 파랑
/// - [us]: 미국 차트 표준 — 매수 초록, 매도 빨강
enum OrderColorMode {
  korean,
  us;

  String get shortLabel => switch (this) {
    OrderColorMode.korean => '한국식 색상',
    OrderColorMode.us => '미국식 색상',
  };

  Color buyColor() => switch (this) {
    OrderColorMode.korean => AppColors.positive,
    OrderColorMode.us => AppColors.buy,
  };

  Color sellColor() => switch (this) {
    OrderColorMode.korean => AppColors.negative,
    OrderColorMode.us => AppColors.sell,
  };

  Color sideColor({required bool isBuy}) => isBuy ? buyColor() : sellColor();
}

const _orderColorModePrefKey = 'dongpa_order_color_mode_v1';

class OrderColorModeNotifier extends StateNotifier<OrderColorMode> {
  OrderColorModeNotifier({OrderColorMode initial = OrderColorMode.korean})
    : super(initial) {
    _load();
  }

  bool _changed = false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_orderColorModePrefKey);
      if (!mounted || raw == null || _changed) return;
      if (raw == OrderColorMode.us.name) {
        state = OrderColorMode.us;
      } else if (raw == OrderColorMode.korean.name) {
        state = OrderColorMode.korean;
      }
    } catch (_) {
      // Fallback cleanly in headless widget tests without plugin registration.
    }
  }

  Future<void> toggle() async {
    final next = state == OrderColorMode.korean
        ? OrderColorMode.us
        : OrderColorMode.korean;
    _changed = true;
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_orderColorModePrefKey, next.name);
    } catch (_) {}
  }
}

final orderColorModeProvider =
    StateNotifierProvider<OrderColorModeNotifier, OrderColorMode>(
      (ref) => OrderColorModeNotifier(),
    );
