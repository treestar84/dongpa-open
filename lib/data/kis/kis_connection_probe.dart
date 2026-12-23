import '../../core/date_format.dart';
import '../../core/trading_date.dart';
import '../../domain/account/account_models.dart';
import 'kis_error_mapper.dart';

const defaultKisConnectionProbeSymbols = ['SOXL', 'AAPL', 'MSFT'];

enum KisProbeStepStatus { pass, skipped }

class KisProbeStep {
  const KisProbeStep({
    required this.label,
    required this.detail,
    required this.status,
  });

  final String label;
  final String detail;
  final KisProbeStepStatus status;
}

class KisConnectionProbeResult {
  const KisConnectionProbeResult({
    required this.steps,
    required this.skippedOptionalCheck,
  });

  final List<KisProbeStep> steps;
  final bool skippedOptionalCheck;

  String get successMessage => skippedOptionalCheck
      ? '연결 검증 완료 — 필수 조회 흐름 통과 (상품 기반 선택 검증은 생략)'
      : '연결 검증 완료 — 필수 조회 흐름 통과';
}

Future<KisConnectionProbeResult> runKisConnectionProbe({
  required Future<void> Function() testAuth,
  required Future<AccountBalance> Function() getBalance,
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
  Future<List<PendingOrder>> Function()? getPendingOrders,
  Future<List<FilledOrder>> Function({
    required String fromDate,
    required String toDate,
  })?
  getFilledOrders,
  Future<double> Function()? getUsdKrwRate,
  DateTime? now,
  List<String> symbols = defaultKisConnectionProbeSymbols,
  String exchange = 'NASD',
}) async {
  final steps = <KisProbeStep>[];
  var skippedOptionalCheck = false;

  await testAuth();
  steps.add(
    const KisProbeStep(
      label: '토큰 발급',
      detail: 'access token 발급 완료',
      status: KisProbeStepStatus.pass,
    ),
  );

  if (getUsdKrwRate != null) {
    final rate = await getUsdKrwRate();
    steps.add(
      KisProbeStep(
        label: '환율 조회',
        detail: '1 USD = ₩${rate.toStringAsFixed(0)}',
        status: KisProbeStepStatus.pass,
      ),
    );
  }

  final balance = await getBalance();
  steps.add(
    KisProbeStep(
      label: '잔고 조회',
      detail:
          '현금 \$${balance.cashUsd.toStringAsFixed(2)} · 보유 ${balance.positions.length}종목',
      status: KisProbeStepStatus.pass,
    ),
  );

  final reference = balance.usdKrwReferenceRate;
  if (getUsdKrwRate == null &&
      reference != null &&
      reference.isFinite &&
      reference > 0) {
    steps.add(
      KisProbeStep(
        label: 'USD 잔고 고시환율',
        detail: '1 USD = ₩${reference.toStringAsFixed(2)}',
        status: KisProbeStepStatus.pass,
      ),
    );
  }

  if (getPendingOrders != null) {
    final pendingOrders = await getPendingOrders();
    steps.add(
      KisProbeStep(
        label: '미체결 조회',
        detail: '미체결 ${pendingOrders.length}건',
        status: KisProbeStepStatus.pass,
      ),
    );
  }

  if (getFilledOrders != null) {
    final baseDate = now ?? DateTime.now();
    final toDate = dateCompact(baseDate);
    final fromDate = dateCompact(shiftCivilDate(baseDate, -29));
    final filledOrders = await getFilledOrders(
      fromDate: fromDate,
      toDate: toDate,
    );
    steps.add(
      KisProbeStep(
        label: '체결내역 조회',
        detail: '최근 30일 ${filledOrders.length}건',
        status: KisProbeStepStatus.pass,
      ),
    );
  }

  final orderableMatched = await _probeOrderable(
    getCurrentPrice: getCurrentPrice,
    getOrderableAmount: getOrderableAmount,
    symbols: symbols,
    exchange: exchange,
    steps: steps,
  );
  skippedOptionalCheck = !orderableMatched;

  return KisConnectionProbeResult(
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
  required List<KisProbeStep> steps,
}) async {
  var sawPrice = false;
  for (final symbol in symbols) {
    CurrentPrice price;
    try {
      price = await getCurrentPrice(symbol: symbol, exchange: exchange);
      sawPrice = true;
    } catch (error) {
      if (!isKisProductUnavailableError(error)) rethrow;
      continue;
    }

    final priceForOrderable = price.price > 0 ? price.price : 1;
    try {
      final orderable = await getOrderableAmount(
        symbol: price.symbol,
        exchange: exchange,
        price: priceForOrderable.toStringAsFixed(2),
      );
      steps.add(
        KisProbeStep(
          label: '현재가 조회',
          detail: '$symbol \$${price.price.toStringAsFixed(2)}',
          status: KisProbeStepStatus.pass,
        ),
      );
      steps.add(
        KisProbeStep(
          label: '주문가능조회',
          detail:
              '$symbol 기준 · 최대 ${orderable.maxOrderableQty}주 · 주문가능 \$${orderable.orderableAmountUsd.toStringAsFixed(2)}',
          status: KisProbeStepStatus.pass,
        ),
      );
      return true;
    } catch (error) {
      if (!isKisProductUnavailableError(error)) rethrow;
    }
  }

  if (sawPrice) {
    steps.add(
      KisProbeStep(
        label: '현재가 조회',
        detail:
            '테스트 종목(${symbols.join('/')}) 중 일부 현재가는 확인했지만 주문가능조회 상품 매칭은 실패했습니다.',
        status: KisProbeStepStatus.pass,
      ),
    );
    steps.add(
      KisProbeStep(
        label: '주문가능조회',
        detail:
            '테스트 종목(${symbols.join('/')})을 이 계좌/환경의 주문가능조회에서 찾지 못해 선택 검증을 생략했습니다. 토큰·잔고 연결은 정상입니다.',
        status: KisProbeStepStatus.skipped,
      ),
    );
  } else {
    steps.add(
      KisProbeStep(
        label: '현재가 조회',
        detail:
            '테스트 종목(${symbols.join('/')})을 KIS에서 찾지 못해 선택 검증을 생략했습니다. 계좌 검증은 잔고 조회로 완료했습니다.',
        status: KisProbeStepStatus.skipped,
      ),
    );
    steps.add(
      const KisProbeStep(
        label: '주문가능조회',
        detail: '현재가 테스트 상품을 찾지 못해 선택 검증을 생략했습니다. 토큰·잔고 연결은 정상입니다.',
        status: KisProbeStepStatus.skipped,
      ),
    );
  }
  return false;
}
