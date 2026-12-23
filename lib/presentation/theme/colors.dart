import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  // 색 규칙: 등락/손익은 핑크(상승·이익)/파랑(하락·손실) 단일 축(marketUp/marketDown ≡ positive/negative). 성공·실패 등 등락과 무관한 상태는 statusOk/statusError를 쓴다.

  // 배경
  static const background = Color(0xFF101010);
  static const surface = Color(0xFF181818);
  static const surfaceVariant = Color(0xFF242424);
  static const border = Color(0xFF343434);

  // 텍스트
  static const textPrimary = Color(0xFFEDEDED);
  static const textSecondary = Color(0xFFB0B0B0);
  static const textMuted = Color(0xFF9A9A9A);

  // 강조
  static const accent = Color(0xFFD8D8D8);
  static const accentLight = Color(0xFFFFFFFF);

  // 상태 (등락/손익 — marketUp/marketDown과 동일 축, 별칭 유지)
  static const positive = Color(0xFFFF4D87);
  static const negative = Color(0xFF4D8DFF);
  static const warning = Color(0xFFFF9500);
  static const info = Color(0xFFA6A6A6);

  // 상태 (등락과 무관한 성공/실패 — 스낵바, 연결 테스트, 승인/거부 등)
  static const statusOk = Color(0xFF34C759);
  static const statusError = Color(0xFFFF3B30);

  // 매수/매도
  static const buy = Color(0xFF34C759);
  static const sell = Color(0xFFFF3B30);

  // 지표 신호
  static const indicatorStrongBuy = Color(0xFF00C853);
  static const indicatorBuy = Color(0xFF34C759);
  static const indicatorHealthy = Color(0xFFA3D977);
  static const indicatorNeutral = Color(0xFFFFD54F);
  static const indicatorCaution = Color(0xFFFF8A3D);
  static const indicatorDanger = Color(0xFFFF7567);
  static const indicatorAvoid = Color(0xFFFF83B2);
  static const indicatorUnavailable = Color(0xFF4A4A4A);

  // 시세
  static const marketUp = Color(0xFFFF4D87);
  static const marketDown = Color(0xFF4D8DFF);
  static const marketAsk = Color(0xFF331B2C);
  static const marketBid = Color(0xFF17243D);
  static const marketSelection = Color(0xFF332130);
  static const marketHeader = Color(0xFF1FAEB4);

  // 비교 차트의 두 시계열. 매매·등락 신호와는 별개다.
  static const seriesPrimary = Color(0xFF69E0CE);
  static const seriesBenchmark = Color(0xFFC3B1FF);
  static const focusAmber = Color(0xFFFFC477);

  // 카드
  static const cardBackground = Color(0xFF181818);
  static const cardBorder = Color(0xFF343434);
}
