import 'package:flutter/material.dart';

import '../theme/colors.dart';

class DsRadius {
  const DsRadius._();

  static const xs = 5.0;
  static const sm = 8.0;
  static const md = 12.0;
}

class DsSpacing {
  const DsSpacing._();

  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const xxl = 24.0;
}

class DsTextStyles {
  const DsTextStyles._();

  static const pageTitle = TextStyle(
    color: AppColors.textPrimary,
    fontSize: 17,
    fontWeight: FontWeight.w800,
  );

  static const sectionLabel = TextStyle(
    color: AppColors.textSecondary,
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.4,
  );

  static const body = TextStyle(
    color: AppColors.textSecondary,
    fontSize: 13,
    height: 1.35,
  );

  static const caption = TextStyle(
    color: AppColors.textMuted,
    fontSize: 11,
    height: 1.3,
  );

  static const value = TextStyle(
    color: AppColors.textPrimary,
    fontSize: 16,
    fontWeight: FontWeight.w800,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 금액·수량이 세로로 정렬되는 곳(리스트, 표, 차트 축)에 쓰는 숫자 전용
  /// 스타일. 폭이 고정폭 숫자로 자리수가 흔들리지 않는다. 색·크기는
  /// `.copyWith`로 덮어써서 쓴다.
  static const numeric = TextStyle(
    color: AppColors.textPrimary,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}

class DsControlStyle {
  const DsControlStyle._();

  static const buttonRadius = 8.0;

  static RoundedRectangleBorder shape([double radius = DsRadius.sm]) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));

  static BorderSide get border => const BorderSide(color: AppColors.border);

  static EdgeInsets get buttonPadding =>
      const EdgeInsets.symmetric(horizontal: 14, vertical: 11);
}
