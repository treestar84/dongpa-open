import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/kis/kis_realtime_client.dart';
import '../../data/market/market_tape.dart';
import '../../domain/market/market_models.dart';
import '../../domain/market/market_trade_summary.dart';
import '../../providers/market_provider.dart';
import '../theme/colors.dart';
import '../widgets/status_chip.dart';
import 'market_detail_content.dart';
import 'market_format.dart';

class TradesView extends ConsumerWidget {
  const TradesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = currentMarketValue(
      ref.watch(selectedMarketRealtimeTapeProvider),
    );
    final client = ref.watch(marketRealtimeClientProvider);
    final symbol = ref.watch(selectedMarketSymbolProvider);
    final demo = ref.watch(marketRealtimeIsDemoProvider);
    final mode = ref.watch(marketDataModeProvider);
    Widget notice(String message) => MarketNotice(
      symbol: symbol,
      child: EmptyMarketData(message: message),
    );
    if (mode.checking) return notice('시세 연결 확인 중');
    if (mode.failed) {
      return MarketNotice(
        symbol: symbol,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => ref.read(marketRefreshProvider)(),
          icon: const Icon(Icons.refresh),
          label: const Text('시세 연결 확인 실패 · 다시 시도'),
        ),
      );
    }
    if (value.isLoading) return notice('체결 수신 대기 중');
    if (client is UnavailableMarketRealtimeClient) {
      return notice('이 조회처는 실시간 체결을 제공하지 않습니다.');
    }
    final frame = value.valueOrNull;
    if (frame != null && frame.listing != symbol.listing) {
      return notice('체결 수신 대기 중');
    }
    if (frame == null || frame.disconnected) {
      return MarketNotice(
        symbol: symbol,
        child: demo
            ? const Text('이 종목의 데모 체결이 없습니다.')
            : TextButton.icon(
                key: const ValueKey('market-tape-retry'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () =>
                    ref.invalidate(selectedMarketRealtimeTapeProvider),
                icon: const Icon(Icons.refresh),
                label: const Text('체결 연결 중단 · 다시 연결'),
              ),
      );
    }
    return _TapeBrowser(
      key: ObjectKey(frame.connection),
      frame: frame,
      symbol: symbol,
      demo: demo,
    );
  }
}

class _TapeBrowser extends StatefulWidget {
  const _TapeBrowser({
    super.key,
    required this.frame,
    required this.symbol,
    required this.demo,
  });

  final MarketTapeFrame frame;
  final MarketSymbol symbol;
  final bool demo;

  @override
  State<_TapeBrowser> createState() => _TapeBrowserState();
}

class _TapeBrowserState extends State<_TapeBrowser> {
  static const _pageSize = 20;
  final _minimum = TextEditingController();
  MarketPriceDirection? _direction;
  MarketTapeFrame? _paused;
  int _page = 0;

  @override
  void dispose() {
    _minimum.dispose();
    super.dispose();
  }

  void _reset() {
    setState(() {
      _direction = null;
      _page = 0;
      _minimum.clear();
    });
  }

  int? _readMinimum() {
    final raw = _minimum.text.trim();
    if (raw.isEmpty) return 1;
    if (!RegExp(r'^[0-9]+$').hasMatch(raw)) return null;
    final n = int.tryParse(raw, radix: 10);
    return n != null && n > 0 ? n : null;
  }

  void _turnPage(int page) {
    // Keep page boundaries stable while reading older trades. The source
    // still rolls forward; no queue is created for incoming events.
    setState(() {
      _paused ??= widget.frame;
      _page = page;
    });
  }

  @override
  Widget build(BuildContext context) {
    final minimum = _readMinimum();
    final data = _paused ?? widget.frame;
    final summary = minimum == null
        ? null
        : MarketTradeSummary.of(
            data.newest,
            direction: _direction,
            minimumQuantity: minimum,
          );
    final count = summary?.trades.length ?? 0;
    final pages = (count / _pageSize).ceil();
    final page = math.min(_page, math.max(0, pages - 1));
    final offset = page * _pageSize;
    final paused = _paused != null;
    final pending = widget.frame.received - data.received;
    final s = widget.symbol;
    return SingleChildScrollView(
      key: const ValueKey('market-tape-scroll'),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MarketReadingNote(s),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${s.normalizedSymbol} · ${s.quoteExchangeCode} · 시장 체결',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (widget.demo)
                const StatusChip(label: '데모 데이터', status: ChipStatus.warn),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '최근 수신한 최대 ${MarketTapeFrame.capacity}건 · 최신 수신순\n시장 체결만 표시하며 내 주문 내역과 장 전체 거래량은 제외합니다.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('market-tape-pause'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                icon: Icon(
                  paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                ),
                label: Text(paused ? '최신으로 복귀' : '목록 멈추기'),
                onPressed: data.received == 0
                    ? null
                    : () => setState(() {
                        _paused = paused ? null : widget.frame;
                        _page = 0;
                      }),
              ),
              if (paused)
                Text(
                  '정지 중 · 새 체결 $pending건',
                  key: const ValueKey('market-tape-pending'),
                ),
              if (_direction != null || _minimum.text.isNotEmpty)
                TextButton(
                  key: const ValueKey('market-tape-reset'),
                  onPressed: _reset,
                  child: const Text('필터 초기화'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              for (final d in <MarketPriceDirection?>[
                null,
                ...MarketPriceDirection.values,
              ])
                ChoiceChip(
                  key: ValueKey('market-tape-filter-${d?.name ?? 'all'}'),
                  label: Text(_label(d)),
                  selected: _direction == d,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: (yes) => setState(() {
                    _direction = yes ? d : null;
                    _page = 0;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('market-tape-minimum'),
            controller: _minimum,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() => _page = 0),
            decoration: InputDecoration(
              labelText: '최소 수량(주)',
              hintText: '1',
              border: const OutlineInputBorder(),
              errorMaxLines: 3,
              errorText: minimum == null ? '1 이상의 유효한 정수를 입력하세요.' : null,
            ),
          ),
          if (summary != null) ...[
            const SizedBox(height: 12),
            Container(
              key: const ValueKey('market-tape-summary'),
              decoration: BoxDecoration(
                color: AppColors.surfaceVariant,
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '선택 범위 $count건 · 합계 ${summary.quantity}주',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text('거래대금 ${summary.notional} USD'),
                ],
              ),
            ),
            if (pages > 1)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                    key: const ValueKey('market-tape-previous'),
                    tooltip: '최근 체결 쪽으로',
                    onPressed: page == 0 ? null : () => _turnPage(page - 1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    '${page + 1} / $pages · ${offset + 1}–${math.min(offset + _pageSize, count)}건',
                  ),
                  IconButton(
                    key: const ValueKey('market-tape-next'),
                    tooltip: '이전 체결 더 보기',
                    onPressed: page + 1 >= pages
                        ? null
                        : () => _turnPage(page + 1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            if (count == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  data.received == 0 ? '수신한 체결이 없습니다.' : '조건에 맞는 체결이 없습니다.',
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
              )
            else ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '체결 시각 · 방향 · 가격(USD) · 수량(주)',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
              for (final (i, tick)
                  in summary.trades.skip(offset).take(_pageSize).indexed)
                _TickRow(key: ValueKey('market-tape-row-$i'), tick: tick),
            ],
          ],
        ],
      ),
    );
  }
}

String _label(MarketPriceDirection? direction) => switch (direction) {
  null => '전체',
  MarketPriceDirection.up => '상승',
  MarketPriceDirection.down => '하락',
  MarketPriceDirection.flat => '보합',
  MarketPriceDirection.unavailable => '방향 미확인',
};

class _TickRow extends StatelessWidget {
  const _TickRow({super.key, required this.tick});
  final MarketTradeTick tick;

  @override
  Widget build(BuildContext context) {
    final color = directionColor(tick.direction);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            marketKst(tick.time),
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            _label(tick.direction),
            style: TextStyle(color: color, fontSize: 12),
          ),
          Text(
            marketPrice(tick.price),
            style: TextStyle(color: color, fontWeight: FontWeight.w800),
          ),
          Text(
            tick.quantity.toString(),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
