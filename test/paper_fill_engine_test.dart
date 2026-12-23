import 'package:flutter_test/flutter_test.dart';
import 'package:trade_bot/data/paper/paper_fill_engine.dart';
import 'package:trade_bot/data/paper/paper_session_models.dart';

PaperOrder _order({
  required String side,
  required double price,
  String method = 'LOC',
  PaperOrderStatus status = PaperOrderStatus.pending,
}) => PaperOrder(
  id: 'PAPER-1',
  submittedAt: DateTime(2026, 7, 14, 9, 30),
  symbol: 'SOXL',
  exchange: 'NAS',
  side: side,
  qty: 10,
  price: price,
  method: method,
  status: status,
);

void main() {
  final closeDate = DateTime(2026, 7, 14);

  group('LOC 매수', () {
    test('지정가가 종가보다 높으면 종가로 체결', () {
      final settled = settleAtClose(
        _order(side: 'buy', price: 21.0),
        20.0,
        closeDate,
      );
      expect(settled.status, PaperOrderStatus.filled);
      expect(settled.fillPrice, 20.0);
      expect(settled.filledAt, closeDate);
    });

    test('지정가 == 종가 경계는 체결(체결가는 항상 종가)', () {
      final settled = settleAtClose(
        _order(side: 'buy', price: 20.0),
        20.0,
        closeDate,
      );
      expect(settled.status, PaperOrderStatus.filled);
      expect(settled.fillPrice, 20.0);
    });

    test('지정가가 종가보다 낮으면 만료', () {
      final settled = settleAtClose(
        _order(side: 'buy', price: 19.99),
        20.0,
        closeDate,
      );
      expect(settled.status, PaperOrderStatus.expired);
      expect(settled.fillPrice, isNull);
    });
  });

  group('LOC 매도', () {
    test('지정가가 종가보다 낮으면 종가로 체결', () {
      final settled = settleAtClose(
        _order(side: 'sell', price: 19.0),
        20.0,
        closeDate,
      );
      expect(settled.status, PaperOrderStatus.filled);
      expect(settled.fillPrice, 20.0);
    });

    test('지정가 == 종가 경계는 체결', () {
      final settled = settleAtClose(
        _order(side: 'sell', price: 20.0),
        20.0,
        closeDate,
      );
      expect(settled.status, PaperOrderStatus.filled);
    });

    test('지정가가 종가보다 높으면 만료', () {
      final settled = settleAtClose(
        _order(side: 'sell', price: 20.01),
        20.0,
        closeDate,
      );
      expect(settled.status, PaperOrderStatus.expired);
    });
  });

  test('MOC는 지정가와 무관하게 무조건 종가 체결', () {
    final settled = settleAtClose(
      _order(side: 'buy', price: 0, method: 'MOC'),
      20.0,
      closeDate,
    );
    expect(settled.status, PaperOrderStatus.filled);
    expect(settled.fillPrice, 20.0);
  });

  test('LIMIT은 LOC와 동일 규칙(보수적 처리)', () {
    final filled = settleAtClose(
      _order(side: 'buy', price: 20.5, method: 'LIMIT'),
      20.0,
      closeDate,
    );
    expect(filled.status, PaperOrderStatus.filled);
    expect(filled.fillPrice, 20.0);

    final expired = settleAtClose(
      _order(side: 'buy', price: 19.5, method: 'LIMIT'),
      20.0,
      closeDate,
    );
    expect(expired.status, PaperOrderStatus.expired);
  });

  test('이미 pending이 아닌 주문은 그대로 반환(재정산 안 함)', () {
    final alreadyFilled = _order(
      side: 'buy',
      price: 21.0,
      status: PaperOrderStatus.filled,
    ).copyWith(fillPrice: 15.0, filledAt: DateTime(2026, 7, 1));
    final result = settleAtClose(alreadyFilled, 20.0, closeDate);
    expect(result.fillPrice, 15.0);
    expect(result.filledAt, DateTime(2026, 7, 1));
  });
}
