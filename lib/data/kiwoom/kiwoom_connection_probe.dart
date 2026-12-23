import '../../core/date_format.dart';
import '../../core/error.dart';
import '../../core/time.dart';
import '../../domain/account/account_models.dart';

const defaultKiwoomConnectionProbeSymbols = ['SOXL', 'AAPL', 'MSFT'];

enum KiwoomProbeStepStatus { pass, skipped }

class KiwoomProbeStep {
  const KiwoomProbeStep({
    required this.label,
    required this.detail,
    required this.status,
  });

  final String label;
  final String detail;
  final KiwoomProbeStepStatus status;
}

class KiwoomConnectionProbeResult {
  const KiwoomConnectionProbeResult({
    required this.steps,
    required this.skippedOptionalCheck,
  });

  final List<KiwoomProbeStep> steps;
  final bool skippedOptionalCheck;

  String get successMessage => skippedOptionalCheck
      ? '연결 검증 완료 — 필수 조회 흐름 통과 (일부 선택 항목은 조회 불가)'
      : '연결 검증 완료 — 필수 조회 흐름 통과';
}

/// Connection verification is read-only. Account query failures must not be
/// reported as a successful connection now that their contracts are implemented.
Future<KiwoomConnectionProbeResult> runKiwoomConnectionProbe({
  required Future<void> Function() testAuth,
  required Future<CurrentPrice> Function({
    required String symbol,
    required String exchange,
  })
  getCurrentPrice,
  required Future<OrderableAmount> Function({
    required String symbol,
    required String exchange,
    required String price,
  })
  getOrderableAmount,
  Future<AccountBalance> Function()? getBalance,
  Future<List<PendingOrder>> Function()? getPendingOrders,
  Future<List<FilledOrder>> Function({
    required String fromDate,
    required String toDate,
  })?
  getFilledOrders,
  Future<double> Function()? getUsdKrwRate,
  DateTime? now,
  List<String> symbols = defaultKiwoomConnectionProbeSymbols,
  String exchange = 'NASD',
}) async {
  final steps = <KiwoomProbeStep>[];
  var skippedOptionalCheck = false;

  await testAuth();
  steps.add(
    const KiwoomProbeStep(
      label: '토큰 발급',
      detail: 'access token 발급 완료',
      status: KiwoomProbeStepStatus.pass,
    ),
  );

  if (getUsdKrwRate != null) {
    try {
      final rate = await getUsdKrwRate();
      steps.add(
        KiwoomProbeStep(
          label: '환율 조회',
          detail: '1 USD = ₩${rate.toStringAsFixed(0)}',
          status: KiwoomProbeStepStatus.pass,
        ),
      );
    } catch (e) {
      skippedOptionalCheck = true;
      steps.add(
        KiwoomProbeStep(
          label: '환율 조회',
          detail: '생략됨: ${_message(e)}',
          status: KiwoomProbeStepStatus.skipped,
        ),
      );
    }
  }

  if (getBalance != null) {
    try {
      final balance = await getBalance();
      steps.add(
        KiwoomProbeStep(
          label: '잔고 조회',
          detail:
              '현금 \$${balance.cashUsd.toStringAsFixed(2)} · 보유 ${balance.positions.length}종목',
          status: KiwoomProbeStepStatus.pass,
        ),
      );
    } catch (e) {
      throw BusinessError('키움 잔고 조회 검증 실패: ${_message(e)}');
    }
  }

  if (getPendingOrders != null) {
    try {
      final pendingOrders = await getPendingOrders();
      steps.add(
        KiwoomProbeStep(
          label: '미체결 조회',
          detail: '미체결 ${pendingOrders.length}건',
          status: KiwoomProbeStepStatus.pass,
        ),
      );
    } catch (e) {
      throw BusinessError('키움 미체결 조회 검증 실패: ${_message(e)}');
    }
  }

  if (getFilledOrders != null) {
    try {
      final baseDate = now ?? nowEt();
      final toDate = dateCompact(baseDate);
      final fromDate = dateCompact(baseDate.subtract(const Duration(days: 30)));
      final filledOrders = await getFilledOrders(
        fromDate: fromDate,
        toDate: toDate,
      );
      steps.add(
        KiwoomProbeStep(
          label: '체결내역 조회',
          detail: '최근 30일 ${filledOrders.length}건',
          status: KiwoomProbeStepStatus.pass,
        ),
      );
    } catch (e) {
      throw BusinessError('키움 체결내역 조회 검증 실패: ${_message(e)}');
    }
  }

  final orderableMatched = await _probeOrderable(
    getCurrentPrice: getCurrentPrice,
    getOrderableAmount: getOrderableAmount,
    symbols: symbols,
    exchange: exchange,
    steps: steps,
  );
  if (!orderableMatched) throw const BusinessError('키움 현재가/주문가능조회 검증에 실패했습니다.');

  return KiwoomConnectionProbeResult(
    steps: steps,
    skippedOptionalCheck: skippedOptionalCheck,
  );
}

Future<bool> _probeOrderable({
  required Future<CurrentPrice> Function({
    required String symbol,
    required String exchange,
  })
  getCurrentPrice,
  required Future<OrderableAmount> Function({
    required String symbol,
    required String exchange,
    required String price,
  })
  getOrderableAmount,
  required List<String> symbols,
  required String exchange,
  required List<KiwoomProbeStep> steps,
}) async {
  for (final symbol in symbols) {
    CurrentPrice price;
    try {
      price = await getCurrentPrice(
        symbol: symbol,
        exchange: symbol == 'SOXL' ? 'AMEX' : exchange,
      );
    } catch (_) {
      continue;
    }

    final priceForOrderable = price.price > 0 ? price.price : 1;
    try {
      final orderable = await getOrderableAmount(
        symbol: price.symbol,
        exchange: symbol == 'SOXL' ? 'AMEX' : exchange,
        price: priceForOrderable.toStringAsFixed(2),
      );
      steps.add(
        KiwoomProbeStep(
          label: '현재가 조회',
          detail: '$symbol \$${price.price.toStringAsFixed(2)}',
          status: KiwoomProbeStepStatus.pass,
        ),
      );
      steps.add(
        KiwoomProbeStep(
          label: '주문가능조회',
          detail:
              '$symbol 기준 · 최대 ${orderable.maxOrderableQty}주 · 주문가능 \$${orderable.orderableAmountUsd.toStringAsFixed(2)}',
          status: KiwoomProbeStepStatus.pass,
        ),
      );
      return true;
    } catch (_) {
      continue;
    }
  }

  steps.add(
    KiwoomProbeStep(
      label: '현재가/주문가능조회',
      detail:
          '테스트 종목(${symbols.join('/')})에서 현재가·주문가능조회 검증에 실패해 생략했습니다. '
          '토큰 발급은 정상입니다.',
      status: KiwoomProbeStepStatus.skipped,
    ),
  );
  return false;
}

String _message(Object error) {
  if (error is AppError) return error.message;
  return error.toString();
}
