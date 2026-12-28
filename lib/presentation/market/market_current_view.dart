import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_realtime_client.dart';
import '../../data/market/market_tape.dart';
import '../../domain/market/market_depth.dart';
import '../../domain/market/market_models.dart';
import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import '../widgets/status_chip.dart';
import 'market_detail_content.dart';
import 'market_format.dart';
import 'market_pins.dart';

class CurrentView extends ConsumerWidget {
  const CurrentView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quote = ref.watch(selectedMarketQuoteProvider);
    final tape = ref.watch(selectedMarketRealtimeTapeProvider);
    final selected = ref.watch(selectedMarketSymbolProvider);
    final mode = ref.watch(marketDataModeProvider);
    if (quote.isLoading) {
      return MarketNotice(
        symbol: selected,
        child: const EmptyMarketData(message: '시세 확인 중'),
      );
    }
    if (quote.hasError) {
      return MarketNotice(
        symbol: selected,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.refresh),
          onPressed: () => ref.read(marketRefreshProvider)(),
          label: const Text('시세 조회 실패 · 다시 시도'),
        ),
      );
    }
    final data = quote.requireValue;
    final known =
        data != null &&
        data.symbol.listing == selected.listing &&
        data.direction != MarketPriceDirection.unavailable;
    return ListView(
      key: ValueKey(selected.listing),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 18),
      children: [
        if (selected.observationNote != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: MarketReadingNote(selected),
          ),
        if (known)
          _QuotePanel(quote: data, source: mode.label)
        else
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${selected.normalizedSymbol} · 시세 확인 불가\n'
                    '${mode.isDemo ? '데모에 없는 종목은 KIS 연결 후 확인하세요.' : '종목과 거래소를 확인하고 다시 조회하세요.'}',
                  ),
                ),
                MarketPinButton(symbol: selected),
              ],
            ),
          ),
        if (known) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 16, 12, 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('호가', style: TextStyle(fontWeight: FontWeight.w800)),
                if (ref.watch(marketRealtimeIsDemoProvider))
                  const StatusChip(label: '데모 데이터', status: ChipStatus.warn),
              ],
            ),
          ),
          _DepthLadder(
            tape: tape,
            selected: selected,
            client: ref.watch(marketRealtimeClientProvider),
          ),
        ],
      ],
    );
  }
}

class _QuotePanel extends StatelessWidget {
  const _QuotePanel({required this.quote, required this.source});
  final MarketQuote quote;
  final String source;

  @override
  Widget build(BuildContext context) {
    final color = directionColor(quote.direction);
    final symbol = quote.symbol;
    return ColoredBox(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        symbol.normalizedSymbol,
                        key: ValueKey(
                          'market-current-symbol-${symbol.normalizedSymbol}',
                        ),
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        symbol.name,
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                MarketPinButton(symbol: symbol),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  marketPrice(quote.price),
                  style: TextStyle(
                    color: color,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  '${signedMoney(quote.change)}  ${signedPercent(quote.changeRate)}',
                  style: TextStyle(color: color, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 18,
              runSpacing: 5,
              children: [
                Text('전일 종가 ${marketPrice(quote.previousClose)} USD'),
                if (quote.confirmedVolume case final volume?)
                  Text('거래량 $volume주')
                else
                  const Text('거래량 미확인'),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '$source · ${symbol.quoteExchangeCode} · 조회 ${marketKst(quote.fetchedAt)}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DepthLadder extends StatelessWidget {
  const _DepthLadder({
    required this.tape,
    required this.selected,
    required this.client,
  });
  final AsyncValue<MarketTapeFrame> tape;
  final MarketSymbol selected;
  final MarketRealtimeClient client;

  Widget _notice(String message) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
    child: Text(
      message,
      style: const TextStyle(color: AppColors.textSecondary),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (client is UnavailableMarketRealtimeClient) {
      return _notice('이 조회처는 실시간 호가를 제공하지 않습니다.');
    }
    if (tape.isLoading) return _notice('호가 수신 대기 중');
    if (tape.hasError) return _notice('호가 연결 중단 · 다시 조회하세요.');
    final frame = tape.requireValue;
    if (frame.listing != selected.listing) return _notice('호가 수신 대기 중');
    List<MarketDepthLevel> levels = const [];
    for (final event in frame.reversed) {
      if (event.symbol.listing != selected.listing) continue;
      if (event is MarketRealtimeUnavailableEvent) {
        return _notice(
          client is FixtureMarketRealtimeClient
              ? '이 종목의 데모 호가가 없습니다.'
              : '호가 연결 중단 · 다시 조회하세요.',
        );
      }
      if (event is MarketDepthSnapshotEvent) {
        levels = event.levels;
        break;
      }
    }
    final book = MarketDepthBook.inspect(levels);
    if (book.issue case final issue?) {
      return _notice(switch (issue) {
        DepthIssue.missing => '수신한 호가가 없습니다.',
        DepthIssue.oneSide => '매수·매도 중 한쪽 호가가 없습니다.',
        DepthIssue.crossed => '매수 호가가 매도 호가를 초과해 표시를 보류합니다.',
        DepthIssue.invalidLevel => '호가 단계·가격·잔량 확인이 필요합니다.',
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in book.asks.reversed) _DepthRow(item),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
          child: Text(
            '최우선 호가 차이  ${book.spread} USD',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        for (final item in book.bids) _DepthRow(item),
        _notice('표시 잔량 합계 · 매도 ${book.askQuantity}주 · 매수 ${book.bidQuantity}주'),
      ],
    );
  }
}

class _DepthRow extends StatelessWidget {
  const _DepthRow(this.item);
  final MarketDepthLevel item;
  @override
  Widget build(BuildContext context) {
    final ask = item.side == MarketDepthSide.ask;
    return ColoredBox(
      color: ask ? AppColors.marketAsk : AppColors.marketBid,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text('${ask ? '매도' : '매수'} ${item.level}'),
            Text(
              marketPrice(item.price),
              style: TextStyle(
                color: ask ? AppColors.marketUp : AppColors.marketDown,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text('${item.quantity}주'),
          ],
        ),
      ),
    );
  }
}
