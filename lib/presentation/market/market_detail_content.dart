import 'package:flutter/material.dart';

import '../../domain/market/market_models.dart';
import '../theme/colors.dart';

/// Keep the complete instrument context in the same scroll as its data.
/// A fixed heading can consume the entire viewport at larger font sizes.
class MarketReadingNote extends StatelessWidget {
  const MarketReadingNote(this.symbol, {super.key});

  final MarketSymbol symbol;

  @override
  Widget build(BuildContext context) {
    final text = symbol.observationNote;
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        text,
        key: const ValueKey('market-symbol-reading-note'),
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 12,
          height: 1.4,
        ),
      ),
    );
  }
}

/// Loading, missing data, connection errors and retries need the same space
/// and pull-to-refresh behaviour as the corresponding successful response.
class MarketNotice extends StatelessWidget {
  const MarketNotice({super.key, required this.symbol, required this.child});

  final MarketSymbol symbol;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: ValueKey(symbol.listing),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MarketReadingNote(symbol),
          Center(child: child),
        ],
      ),
    );
  }
}
