import 'package:flutter/material.dart';

import '../../domain/market/market_models.dart';
import '../theme/colors.dart';

class IndicatorsHeader extends StatelessWidget {
  const IndicatorsHeader({
    super.key,
    required this.selectedSymbol,
    required this.symbols,
    required this.intervalLabel,
    required this.modeLabel,
    required this.onSymbolChanged,
  });

  final MarketSymbol selectedSymbol;
  final List<MarketSymbol> symbols;
  final String intervalLabel;
  final String modeLabel;
  final ValueChanged<MarketSymbol> onSymbolChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          const Icon(Icons.analytics, color: AppColors.accentLight, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SymbolSelector(
                  selectedSymbol: selectedSymbol,
                  symbols: symbols,
                  onChanged: onSymbolChanged,
                ),
                Text(
                  '$intervalLabel · $modeLabel',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (selectedSymbol.observationNote != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    selectedSymbol.observationNote!,
                    key: const ValueKey('indicator-symbol-reading-note'),
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SymbolSelector extends StatelessWidget {
  const _SymbolSelector({
    required this.selectedSymbol,
    required this.symbols,
    required this.onChanged,
  });

  final MarketSymbol selectedSymbol;
  final List<MarketSymbol> symbols;
  final ValueChanged<MarketSymbol> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonHideUnderline(
      child: DropdownButton<MarketSymbol>(
        key: const ValueKey('indicator-symbol-selector'),
        value: _selectedValue,
        isDense: false,
        itemHeight: null,
        isExpanded: true,
        selectedItemBuilder: (context) => [
          for (final symbol in symbols) Text(symbol.normalizedSymbol),
        ],
        dropdownColor: AppColors.surface,
        iconEnabledColor: AppColors.textSecondary,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w900,
        ),
        items: [
          for (final symbol in symbols)
            DropdownMenuItem<MarketSymbol>(
              value: symbol,
              child: Row(
                children: [
                  Text(symbol.normalizedSymbol),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      symbol.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
        onChanged: (symbol) {
          if (symbol == null) return;
          onChanged(symbol);
        },
      ),
    );
  }

  MarketSymbol get _selectedValue {
    for (final symbol in symbols) {
      if (symbol.normalizedSymbol == selectedSymbol.normalizedSymbol) {
        return symbol;
      }
    }
    return symbols.first;
  }
}
