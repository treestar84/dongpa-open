import '../../domain/dongpa/dongpa_types.dart';
import '../../domain/protections/protection_models.dart';
import '../kis/mock_submit_history_store.dart';

/// 동파 엔진 산출물([DongpaState])과 주문 제출 이력을 [ProtectionContext]로
/// 조립하는 순수 함수. 엔진/브로커를 수정하지 않고 이미 계산된 결과만 읽어
/// 매핑한다(불변조건 §6-1, exit_owner 규율 §6-5).
///
/// **룩백 기준**: 각 가드의 `lookbackDays`는 거래일이 아니라 **캘린더일**
/// 기준으로 해석된다([Protection] 구현이 `asOf.subtract(Duration(days:...))`로
/// 컷오프를 잡기 때문). 여기서 넘기는 [asOf]도 동일한 캘린더 시간축이어야 한다.
ProtectionContext buildProtectionContext({
  required DongpaState state,
  required List<KisMockSubmitHistoryEntry> submitHistory,
  required DateTime asOf,
  double proposedOrderNotional = 0,
}) {
  final closedTrades = <ClosedTradeSummary>[];
  final equityCurve = <EquityPoint>[];

  for (final row in state.records) {
    final rowDate = _parseDate(row.date);
    if (rowDate != null) {
      equityCurve.add(
        EquityPoint(date: rowDate, totalAssets: row.totalAssets),
      );
    }

    // 청산 완료 거래만 손절/쿨다운 판정에 반영한다. wasStopLoss는 sellDate가
    // stopLossDate와 같을 때만 참이다 — stopLossDate는 매수 시 전 포지션에
    // "이 날짜까지 강제청산" 예정일로 채워지므로 `!= null`만으로는 정상 목표가
    // 청산까지 손절로 오분류한다. 정상 목표가(LOC) 체결은 stopLossDate 이전
    // 날짜에서만 발생하도록 시뮬레이터가 강제하므로(reflection_builder.dart:
    // 109-112의 _isStopLossExit와 동일 판정) sellDate == stopLossDate만 손절.
    if (row.sellDate != null && row.sellDate!.isNotEmpty) {
      final sellDate = _parseDate(row.sellDate!);
      if (sellDate != null) {
        closedTrades.add(
          ClosedTradeSummary(
            date: sellDate,
            realizedPnl: row.realizedPnl ?? 0,
            wasStopLoss: row.stopLossDate != null &&
                row.stopLossDate!.isNotEmpty &&
                row.sellDate == row.stopLossDate,
          ),
        );
      }
    }
  }

  // 보유 노출 = 총자산 − 현금(보유 종목 평가금액). 음수 방지로 0 하한.
  final currentExposure = (state.totalAssets - state.cashBalance).clamp(
    0.0,
    double.infinity,
  );

  // 제출 이력 스키마(KisMockSubmitHistoryEntry)에는 성공/실패·에러 필드가
  // 없다 — 요청 shaping에 성공한 기록만 적재되고, 검증 실패는 이력에 남지
  // 않는다. 따라서 전부 성공 시도로만 매핑한다(정직한 매핑: 실제로 전부
  // 성공 기록이다). 이 때문에 StagnationBreaker는 실전에서 발동할 수 없어
  // '준비 중'으로 처리하고 프로덕션 체인·설정 UI에서 제외한다. 제출 경로가
  // 실패/에러를 기록하기 시작하면 여기서 succeeded/errorKey를 실제 값으로
  // 매핑하고 buildChain·UI에서 재활성화한다.
  final submitAttempts = submitHistory
      .map(
        (e) => SubmitAttempt(timestamp: e.createdAt, succeeded: true),
      )
      .toList();

  return ProtectionContext(
    recentClosedTrades: closedTrades,
    equityCurve: equityCurve,
    currentExposure: currentExposure,
    totalAssets: state.totalAssets,
    proposedOrderNotional: proposedOrderNotional,
    recentSubmitAttempts: submitAttempts,
    asOf: asOf,
  );
}

DateTime? _parseDate(String value) {
  final datePart = value.length >= 10 ? value.substring(0, 10) : value;
  final parts = datePart.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  return DateTime(year, month, day);
}
