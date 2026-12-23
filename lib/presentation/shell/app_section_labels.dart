import '../indicators/market_signals_tab.dart';
import 'nav_state.dart';

String marketSignalsLabel(MarketSignalsSection section) => switch (section) {
  MarketSignalsSection.reading => '시장 해석',
  MarketSignalsSection.quotes => '시세',
  MarketSignalsSection.symbol => '종목 지표',
  MarketSignalsSection.macro => '거시 지표',
};

String operationsLabel(OperationsSection section) => switch (section) {
  OperationsSection.config => '설정',
  OperationsSection.data => '데이터',
  OperationsSection.orderPrep => '주문',
  OperationsSection.live => '모니터링',
  OperationsSection.audit => '감사',
  OperationsSection.advanced => '고급',
};

String accountLabel(AccountSection section) => switch (section) {
  AccountSection.summary => '잔고',
  AccountSection.reconciliation => '동파 대사',
  AccountSection.holdings => '보유',
  AccountSection.orders => '주문/체결',
};
