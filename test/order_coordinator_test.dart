// OrderCoordinator(§10, REQ-070~077) 골든 테스트 — §10.3 시나리오 표(S1~S6)를
// 리터럴로 고정한다. S7(대사 조율)은 test/order_reconciliation_test.dart의
// 별도 케이스로 검증한다(§10.2 — 병합 주문도 orderNo 매칭이라 기존 로직 그대로
// 통과함을 증명).
import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/domain/bigloop/order_coordinator.dart';

CoordinatorLine _line(
  String strategyId,
  String symbol,
  CoordinatorSide side,
  double price,
  int qty,
  String sourceRef, {
  String method = 'LOC',
}) => CoordinatorLine(
  strategyId: strategyId,
  symbol: symbol,
  side: side,
  price: price,
  qty: qty,
  method: method,
  sourceRef: sourceRef,
);

void main() {
  group('S1 단일 루프', () {
    test('충돌·병합 없이 그대로 통과한다', () {
      final result = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 21.0, 5, 'd1'),
        ],
        availableCashUsd: 100000,
      );
      expect(result.submitLines, hasLength(1));
      expect(result.submitLines.single.qty, 5);
      expect(result.suppressedLines, isEmpty);
    });
  });

  group('S2 같은 방향 병합(REQ-070)', () {
    test('근접가격(±\$0.01) 매도 라인은 하나로 합쳐지고 sourceRef가 보존된다', () {
      final result = coordinateOrderLines(
        lines: [
          _line(
            'dongpa_soxl',
            'SOXL',
            CoordinatorSide.sell,
            24.00,
            2,
            'd-sell-1',
          ),
          _line(
            'breakout_soxl',
            'SOXL',
            CoordinatorSide.sell,
            24.00,
            3,
            'b-sell-1',
          ),
        ],
        availableCashUsd: 100000,
      );
      expect(result.submitLines, hasLength(1));
      final merged = result.submitLines.single;
      expect(merged.qty, 5);
      expect(merged.sourceRefs, ['d-sell-1', 'b-sell-1']);
      expect(merged.strategyIds, ['dongpa_soxl', 'breakout_soxl']);
      expect(result.suppressedLines, isEmpty);
    });

    test('밴드 안(\$0.005 차이)은 병합, 밴드 밖(\$0.02 차이)은 별개 라인', () {
      // IEEE754 double에서 24.00-24.01 같은 십진 리터럴의 차는 정확히 0.01이
      // 아닐 수 있어(예: 0.010000000000000675) 경계값 자체를 테스트하면
      // 부동소수점 잡음을 검증하게 된다(drawdown_gate 테스트와 동일 이유로
      // 브래킷 방식을 쓴다 — 밴드 안/밖을 명확히 벌려서 검증).
      final within = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.sell, 24.000, 2, 'a'),
          _line('breakout_soxl', 'SOXL', CoordinatorSide.sell, 24.005, 3, 'b'),
        ],
        availableCashUsd: 100000,
      );
      expect(within.submitLines, hasLength(1));

      final outside = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.sell, 24.00, 2, 'a'),
          _line('breakout_soxl', 'SOXL', CoordinatorSide.sell, 24.02, 3, 'b'),
        ],
        availableCashUsd: 100000,
      );
      expect(outside.submitLines, hasLength(2));
    });

    test('가격이 근접해도 주문유형(LOC/MOC)이 다르면 병합하지 않는다', () {
      // method가 병합 조건에서 빠지면 서로 다른 TIF의 주문이 하나로 취급돼
      // 예수금 경합 축소 배분·억제 판정이 뒤섞인다.
      final result = coordinateOrderLines(
        lines: [
          _line(
            'dongpa_soxl',
            'SOXL',
            CoordinatorSide.sell,
            24.00,
            2,
            'd-sell',
            method: 'LOC',
          ),
          _line(
            'breakout_soxl',
            'SOXL',
            CoordinatorSide.sell,
            24.005,
            3,
            'b-sell',
            method: 'MOC',
          ),
        ],
        availableCashUsd: 100000,
      );
      expect(result.submitLines, hasLength(2));
      expect(result.submitLines.map((l) => l.method), ['LOC', 'MOC']);
    });
  });

  group('S3 교차 반대방향(DEC-7)', () {
    test('매도 5 전량 제출, 매수 3 당일 억제', () {
      final result = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 25.0, 3, 'd-buy'),
          _line(
            'breakout_soxl',
            'SOXL',
            CoordinatorSide.sell,
            24.0,
            5,
            'b-sell',
          ),
        ],
        availableCashUsd: 100000,
      );
      expect(result.submitLines, hasLength(1));
      expect(result.submitLines.single.side, CoordinatorSide.sell);
      expect(result.submitLines.single.qty, 5);
      expect(result.suppressedLines, hasLength(1));
      expect(result.suppressedLines.single.line.qty, 3);
      expect(result.suppressedLines.single.reason, contains('자전거래 방지'));
    });
  });

  group('S4 비교차 반대방향(DEC-7/DEC-9 — 교차 여부 무관)', () {
    test('매도 3 제출, 매수 5 당일 억제 — 정상적인 동파 매수<매도 케이스도 차단', () {
      final result = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 21.0, 5, 'd-buy'),
          _line(
            'breakout_soxl',
            'SOXL',
            CoordinatorSide.sell,
            24.0,
            3,
            'b-sell',
          ),
        ],
        availableCashUsd: 100000,
      );
      expect(result.submitLines, hasLength(1));
      expect(result.submitLines.single.side, CoordinatorSide.sell);
      expect(result.submitLines.single.qty, 3);
      expect(result.suppressedLines.single.line.qty, 5);
    });
  });

  group('S5 예수금 부족(REQ-074)', () {
    test('매수 총액이 가용 예수금을 초과하면 비율 축소된다', () {
      final result = coordinateOrderLines(
        lines: [
          _line(
            'dongpa_soxl',
            'SOXL',
            CoordinatorSide.buy,
            24.0,
            500,
            'd-buy',
          ), // $12,000
        ],
        availableCashUsd: 9000,
      );
      expect(result.cashJudgmentDeferred, isFalse);
      // scaleFactor = 9000/12000 = 0.75 → 500*0.75 = 375.
      expect(result.submitLines.single.qty, 375);
      expect(result.cashAdjustments, hasLength(1));
      expect(result.cashAdjustments.single.originalQty, 500);
      expect(result.cashAdjustments.single.adjustedQty, 375);
      expect(result.rationale.any((r) => r.contains('예수금 부족')), isTrue);
    });

    test('축소 결과 수량이 0이 되면 제출 목록에서 빠지고 기록만 남는다', () {
      final result = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 100.0, 1, 'd-buy'),
        ],
        availableCashUsd: 1, // scaleFactor 매우 작음 → floor(1*0.01)=0
      );
      expect(result.submitLines, isEmpty);
      expect(result.cashAdjustments.single.adjustedQty, 0);
    });

    test('예수금 충분하면 축소하지 않는다', () {
      final result = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 24.0, 10, 'd'),
        ],
        availableCashUsd: 100000,
      );
      expect(result.submitLines.single.qty, 10);
      expect(result.cashAdjustments, isEmpty);
    });

    test('USD 예수금 미확인(null·NaN·음수) → 판정 보류, 후보 수량은 유지', () {
      for (final bad in [null, double.nan, -100.0]) {
        final result = coordinateOrderLines(
          lines: [
            _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 24.0, 1000, 'd'),
          ],
          availableCashUsd: bad,
        );
        expect(result.cashJudgmentDeferred, isTrue, reason: 'cash=$bad');
        expect(
          result.cashDeferralReason,
          bad == null
              ? CashDeferralReason.usdCashUnverified
              : CashDeferralReason.invalidCash,
        );
        expect(result.cashDeferralMessage, isNot(contains('환율 조회 손상')));
        expect(result.submitLines.single.qty, 1000, reason: 'cash=$bad');
        expect(result.cashAdjustments, isEmpty, reason: 'cash=$bad');
        expect(result.rationale.any((r) => r.contains('확인')), isTrue);
      }
    });

    test('병합된 여러 전략 라인은 각자 원 수량 비율대로 축소가 배분된다(과다 제출 방지)', () {
      // 동파 300주 + 돌파 100주가 같은 방향·근접가격으로 병합(합계 400주,
      // 단가 24 → 총액 $9,600). 가용 예수금 $4,800 → scaleFactor 0.5.
      // 병합 라인 전체가 아니라 dongpa_soxl 한 곳에만 조정 기록이 남으면,
      // breakout_soxl은 evaluateCoordinationGate가 fail-open으로 원래 100주를
      // 그대로 제출해 실제 제출 총량이 축소 목표를 초과한다.
      final result = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 24.0, 300, 'd-buy'),
          _line(
            'breakout_soxl',
            'SOXL',
            CoordinatorSide.buy,
            24.0,
            100,
            'b-buy',
          ),
        ],
        availableCashUsd: 4800,
      );

      expect(result.cashAdjustments, hasLength(2));
      final dongpaAdj = result.cashAdjustments.firstWhere(
        (a) => a.strategyId == 'dongpa_soxl',
      );
      final breakoutAdj = result.cashAdjustments.firstWhere(
        (a) => a.strategyId == 'breakout_soxl',
      );
      expect(dongpaAdj.originalQty, 300);
      expect(dongpaAdj.adjustedQty, 150); // 300*0.5
      expect(breakoutAdj.originalQty, 100);
      expect(breakoutAdj.adjustedQty, 50); // 100*0.5

      // 두 전략이 각자 자기 조정 수량으로 제출하면 합계가 축소 목표(200)와
      // 일치한다 — 어느 한쪽도 원래 수량 그대로 새어나가지 않는다.
      expect(dongpaAdj.adjustedQty + breakoutAdj.adjustedQty, 200);
    });
  });

  group('S6 SGOV 독립(REQ-072 정신)', () {
    test('SOXL 반대방향 충돌이 있어도 SGOV 매수는 영향받지 않는다', () {
      final result = coordinateOrderLines(
        lines: [
          _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 21.0, 5, 'd-buy'),
          _line(
            'breakout_soxl',
            'SOXL',
            CoordinatorSide.sell,
            24.0,
            3,
            'b-sell',
          ),
          _line(
            'bond_sgov',
            'SGOV',
            CoordinatorSide.buy,
            100.5,
            50,
            'bond-buy',
          ),
        ],
        availableCashUsd: 100000,
      );
      final sgovLine = result.submitLines.firstWhere((l) => l.symbol == 'SGOV');
      expect(sgovLine.qty, 50);
      expect(result.suppressedLines, hasLength(1));
      expect(result.suppressedLines.single.line.symbol, 'SOXL');
    });

    test('SGOV 매수는 SOXL 예수금 경합 계산에 함께 포함된다(같은 USD 예수금 공유)', () {
      final result = coordinateOrderLines(
        lines: [
          _line(
            'dongpa_soxl',
            'SOXL',
            CoordinatorSide.buy,
            20.0,
            100,
            'd-buy',
          ), // $2000
          _line(
            'bond_sgov',
            'SGOV',
            CoordinatorSide.buy,
            100.0,
            80,
            'bond-buy',
          ), // $8000
        ],
        availableCashUsd: 5000, // 총 $10000 중 $5000만 가용 → 50%
      );
      final soxl = result.submitLines.firstWhere((l) => l.symbol == 'SOXL');
      final sgov = result.submitLines.firstWhere((l) => l.symbol == 'SGOV');
      expect(soxl.qty, 50); // 100*0.5
      expect(sgov.qty, 40); // 80*0.5
    });
  });

  group('결정론', () {
    test('같은 입력은 항상 같은 결과', () {
      final lines = [
        _line('dongpa_soxl', 'SOXL', CoordinatorSide.buy, 21.0, 5, 'd'),
        _line('breakout_soxl', 'SOXL', CoordinatorSide.sell, 24.0, 3, 'b'),
      ];
      final a = coordinateOrderLines(lines: lines, availableCashUsd: 100000);
      final b = coordinateOrderLines(lines: lines, availableCashUsd: 100000);
      expect(a.submitLines.single.qty, b.submitLines.single.qty);
      expect(
        a.suppressedLines.single.line.qty,
        b.suppressedLines.single.line.qty,
      );
    });
  });
}
