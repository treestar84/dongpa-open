/// OrderCoordinator(§10, REQ-070~077) — 순수 함수.
///
/// 여러 작은루프(동파·돌파·bond_sgov)가 낸 주문 라인을 승인 큐에 올리기 전에
/// 한 번 모아 조정한다. 확정 규칙(DEC-7/DEC-9, 2026-07-26 KIS 실측): **KIS는
/// 당일(거래일) 동일 종목 반대방향 거래 자체를 차단한다** — 동시 접수 여부,
/// 미체결 존재 여부, 가격 교차 여부와 무관하게 어떤 제출 순서로도 회피 불가.
/// 따라서 반대방향 충돌은 항상 "매도 전량 제출·매수 전량 당일 억제"로
/// 해소하며, 사후 정산(넷팅)은 시도하지 않는다(원장 무결성 리스크가 없다).
///
/// I/O 없음. 감사 기록·저장은 호출자(provider) 몫이다.
library;

/// 매매 방향.
enum CoordinatorSide { buy, sell }

/// 작은루프가 낸 주문 라인 하나(브로커 중립 표현). [sourceRef]는 그 루프
/// 내부에서 이 라인을 식별하는 키(예: 동파의 매수일자, bond_sgov의 리밸런싱
/// 사유)로, 병합·억제 이후에도 원본 라인을 추적할 수 있게 보존한다.
class CoordinatorLine {
  const CoordinatorLine({
    required this.strategyId,
    required this.symbol,
    required this.side,
    required this.price,
    required this.qty,
    required this.method,
    required this.sourceRef,
  });

  final String strategyId;
  final String symbol;
  final CoordinatorSide side;
  final double price;
  final int qty;

  /// 'LOC' | 'MOC'.
  final String method;
  final String sourceRef;
}

/// 동일종목·동일방향·근접가격(±$0.01) 라인을 하나로 합친 결과(REQ-070).
class MergedLine {
  const MergedLine({
    required this.symbol,
    required this.side,
    required this.price,
    required this.qty,
    required this.method,
    required this.sourceRefs,
    required this.strategyIds,
    this.originalQtys,
  });

  final String symbol;
  final CoordinatorSide side;

  /// 대표 가격 — 병합 그룹의 첫 라인 가격(밴드 ±$0.01 안에서 앵커).
  final double price;
  final int qty;
  final String method;
  final List<String> sourceRefs;
  final List<String> strategyIds;

  /// [strategyIds]/[sourceRefs]와 같은 순서로 대응하는, 병합 전 각 라인의
  /// 원래 수량. null이면(직접 생성된 단일 라인 등) 예수금 경합 조정이 첫
  /// 항목에만 전액 귀속되는 이전 동작으로 폴백한다 — 실제 조정 경로
  /// ([_mergeLines])는 항상 채워서 넘긴다.
  final List<int>? originalQtys;

  MergedLine copyWith({int? qty}) => MergedLine(
    symbol: symbol,
    side: side,
    price: price,
    qty: qty ?? this.qty,
    method: method,
    sourceRefs: sourceRefs,
    strategyIds: strategyIds,
    originalQtys: originalQtys,
  );
}

/// 당일 반대방향 충돌로 억제된 매수 라인(REQ-071/073). 다음 운영일 각 루프의
/// 일일 재계산에 자연 반영되므로, 여기서는 "왜 오늘 못 나갔는지"만 기록한다.
class SuppressedLine {
  const SuppressedLine({required this.line, required this.reason});

  final MergedLine line;
  final String reason;
}

/// 예수금 경합으로 인한 축소 조정 기록(REQ-074).
class CashAdjustment {
  const CashAdjustment({
    required this.originalQty,
    required this.adjustedQty,
    required this.strategyId,
    required this.sourceRef,
  });

  final int originalQty;
  final int adjustedQty;
  final String strategyId;
  final String sourceRef;
}

/// 예수금 경합 미리보기를 보류한 이유. 주문 승인/전송 권한이 아니다.
enum CashDeferralReason {
  accountUnavailable,
  snapshotIncomplete,
  usdCashUnverified,
  invalidCash,
  authentication,
  network,
  inquiryFailed;

  String get guidance => switch (this) {
    accountUnavailable =>
      '연결된 계좌의 조회 결과가 없습니다. 설정에서 선택한 증권사·계좌 연결을 확인하고 계좌를 다시 조회하세요.',
    snapshotIncomplete =>
      '계좌 조회 일부 또는 전체가 실패했습니다. 잔고·미체결·체결내역 중 실패한 항목을 계좌 탭에서 확인하고 다시 조회하세요. 확인된 잔고가 있어도 전체 조회 오류가 해결되기 전에는 경합 판정을 보류합니다.',
    usdCashUnverified =>
      '통화별 USD 예수금이 미확인입니다. 계좌 탭의 USD 예수금 확인 상태를 확인하세요. RP 평가금액을 현금으로 더하지 않습니다. RP 보유 중이라면 증권사에서 RP 매도 완료와 USD 잔액을 확인한 뒤 다시 조회하세요.',
    invalidCash =>
      'USD 예수금 응답에 음수 또는 확인할 수 없는 숫자가 있습니다. 계좌를 다시 조회하고 증권사 USD 잔액과 대조하세요. 정상적인 0달러는 이 오류에 해당하지 않습니다.',
    authentication => '계좌 조회 인증에 실패했습니다. 선택한 증권사의 연결·인증 상태를 확인하고 다시 조회하세요.',
    network => '계좌 조회 통신에 실패했습니다. 네트워크 연결을 확인하고 계좌를 다시 조회하세요.',
    inquiryFailed => '계좌 조회를 완료하지 못했습니다. 계좌 탭에서 연결·조회 오류를 확인하고 다시 조회하세요.',
  };

  String get message =>
      '예수금 경합 판정 보류 — $guidance 표시된 주문은 예수금 검증 전 후보입니다. 실제 제출 전 대사·자금·승인 검사는 별도로 수행합니다.';
}

/// [coordinateOrderLines]의 산출물. 예수금 보류 시에는 검증 전 후보를 포함한다.
class CoordinationResult {
  const CoordinationResult({
    required this.submitLines,
    required this.suppressedLines,
    required this.cashAdjustments,
    required this.cashJudgmentDeferred,
    required this.rationale,
    this.cashDeferralReason,
  });

  final List<MergedLine> submitLines;
  final List<SuppressedLine> suppressedLines;

  /// 예수금 부족으로 수량이 축소된 라인들(수량 0으로 축소된 라인은
  /// [submitLines]에서 제외되고 여기 기록만 남는다).
  final List<CashAdjustment> cashAdjustments;

  /// true면 검증된 USD 예수금이 없어 경합 판정을 보류했다(REQ-021).
  /// 후보 매수 수량은 축소하지 않으며, 실제 제출 전 안전 검사와 별개다.
  final bool cashJudgmentDeferred;
  final CashDeferralReason? cashDeferralReason;
  String get cashDeferralMessage =>
      (cashDeferralReason ?? CashDeferralReason.usdCashUnverified).message;

  final List<String> rationale;
}

const double _priceMergeBand = 0.01;

/// §10.1 파이프라인 본체.
///
/// [availableCashUsd]가 null이거나 비유한·음수이면 검증된 예수금 미확인으로 보고
/// 경합 판정을 보류한다(REQ-021/074).
CoordinationResult coordinateOrderLines({
  required List<CoordinatorLine> lines,
  required double? availableCashUsd,
  CashDeferralReason? cashDeferralReason,
}) {
  final rationale = <String>[];

  // (1) 동일종목·동일방향·근접가격 병합(REQ-070).
  final merged = _mergeLines(lines);

  // (2) 반대방향 충돌 — 매도 전량 제출, 매수 전량 당일 억제(DEC-7/DEC-9,
  // REQ-071/073). 심볼별로 독립 판정한다 — bond_sgov(SGOV)는 dongpa/breakout
  // (SOXL)과 심볼이 달라 서로 영향을 주지 않는다(REQ-072 정신, S6).
  final bySymbol = <String, List<MergedLine>>{};
  for (final line in merged) {
    bySymbol.putIfAbsent(line.symbol, () => []).add(line);
  }

  final submit = <MergedLine>[];
  final suppressed = <SuppressedLine>[];
  for (final entry in bySymbol.entries) {
    final symbol = entry.key;
    final buys = entry.value.where((l) => l.side == CoordinatorSide.buy);
    final sells = entry.value.where((l) => l.side == CoordinatorSide.sell);
    if (buys.isNotEmpty && sells.isNotEmpty) {
      submit.addAll(sells);
      for (final buy in buys) {
        suppressed.add(
          SuppressedLine(
            line: buy,
            reason:
                '자전거래 방지 — KIS는 당일 동일 종목($symbol) 반대방향 거래를 '
                '차단합니다. 오늘은 매도를 우선 제출하고, 이 매수는 다음 운영일에 '
                '재계산됩니다.',
          ),
        );
      }
      rationale.add(
        '$symbol: 매도 ${sells.length}건 제출, 매수 ${buys.length}건 당일 억제(DEC-7)',
      );
    } else {
      submit.addAll(entry.value);
    }
  }

  // (3) 예수금 경합(REQ-074, fail-closed REQ-021).
  final cashJudgmentDeferred =
      availableCashUsd == null ||
      !availableCashUsd.isFinite ||
      availableCashUsd < 0;
  final deferralReason = cashJudgmentDeferred
      ? cashDeferralReason ??
            (availableCashUsd == null
                ? CashDeferralReason.usdCashUnverified
                : CashDeferralReason.invalidCash)
      : null;
  final cashAdjustments = <CashAdjustment>[];
  var finalSubmit = submit;

  if (cashJudgmentDeferred) {
    rationale.add(deferralReason!.message);
  } else {
    final buyLines = submit
        .where((l) => l.side == CoordinatorSide.buy)
        .toList();
    final totalBuyNotional = buyLines.fold<double>(
      0.0,
      (s, l) => s + l.price * l.qty,
    );
    if (totalBuyNotional > availableCashUsd && totalBuyNotional > 0) {
      final scaleFactor = availableCashUsd / totalBuyNotional;
      rationale.add(
        '예수금 부족 — 매수 총액 \$${totalBuyNotional.toStringAsFixed(2)} > '
        '가용 \$${availableCashUsd.toStringAsFixed(2)}. '
        '비율 ${(scaleFactor * 100).toStringAsFixed(1)}%로 축소 제안',
      );
      final sellLines = submit.where((l) => l.side == CoordinatorSide.sell);
      final adjustedBuys = <MergedLine>[];
      for (final line in buyLines) {
        // 병합 라인이 여러 전략으로 구성됐으면(동파+돌파가 같은 날 SOXL을
        // 같은 방향으로 냄) 축소분을 첫 전략에만 기록하면 안 된다 — 각
        // 전략은 독립적으로 자기 게이트(evaluateCoordinationGate)를 조회해
        // 제출하므로, 기록에 없는 전략은 원래 수량 그대로 새어나가 예수금
        // 안전장치가 무력화된다. 전략별 원 수량 비율대로 나눠 기록한다.
        final perLineQtys = line.originalQtys ?? [line.qty];
        var lineAdjustedTotal = 0;
        for (var i = 0; i < line.strategyIds.length; i++) {
          final originalQty = i < perLineQtys.length
              ? perLineQtys[i]
              : line.qty;
          final adjustedQty = (originalQty * scaleFactor).floor();
          lineAdjustedTotal += adjustedQty;
          cashAdjustments.add(
            CashAdjustment(
              originalQty: originalQty,
              adjustedQty: adjustedQty,
              strategyId: line.strategyIds[i],
              sourceRef: line.sourceRefs[i],
            ),
          );
        }
        if (lineAdjustedTotal > 0) {
          adjustedBuys.add(line.copyWith(qty: lineAdjustedTotal));
        }
      }
      finalSubmit = [...sellLines, ...adjustedBuys];
    }
  }

  return CoordinationResult(
    submitLines: finalSubmit,
    suppressedLines: suppressed,
    cashAdjustments: cashAdjustments,
    cashJudgmentDeferred: cashJudgmentDeferred,
    cashDeferralReason: deferralReason,
    rationale: rationale,
  );
}

List<MergedLine> _mergeLines(List<CoordinatorLine> lines) {
  final merged = <MergedLine>[];
  for (final line in lines) {
    var matched = false;
    for (var i = 0; i < merged.length; i++) {
      final m = merged[i];
      if (m.symbol == line.symbol &&
          m.side == line.side &&
          m.method == line.method &&
          (m.price - line.price).abs() <= _priceMergeBand) {
        merged[i] = MergedLine(
          symbol: m.symbol,
          side: m.side,
          price: m.price,
          qty: m.qty + line.qty,
          method: m.method,
          sourceRefs: [...m.sourceRefs, line.sourceRef],
          strategyIds: [...m.strategyIds, line.strategyId],
          originalQtys: [...?m.originalQtys, line.qty],
        );
        matched = true;
        break;
      }
    }
    if (!matched) {
      merged.add(
        MergedLine(
          symbol: line.symbol,
          side: line.side,
          price: line.price,
          qty: line.qty,
          method: line.method,
          sourceRefs: [line.sourceRef],
          strategyIds: [line.strategyId],
          originalQtys: [line.qty],
        ),
      );
    }
  }
  return merged;
}
