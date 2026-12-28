import 'trading_date.dart';

/// Quantities used for identity checks must survive downstream numeric
/// conversions exactly. Do not normalize scientific notation or fractions.
const maxExactShares = 9007199254740991;
final _whole = RegExp(r'^[0-9]+(?:\.0+)?$');
final _unsafeIdentifier = RegExp(
  r'[\s\x00-\x1f\x7f-\x9f\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]',
);
final _allZeroes = RegExp(r'^0+$');

int? exactShares(String? value, {bool allowZero = false}) {
  if (value == null || value.length > 64 || !_whole.hasMatch(value)) {
    return null;
  }
  final n = int.tryParse(value.split('.').first, radix: 10);
  if (n == null || n > maxExactShares || n < (allowZero ? 0 : 1)) return null;
  return n;
}

int? sumShares(Iterable<int?> counts) {
  var total = 0;
  for (final count in counts) {
    if (count == null || count < 0 || count > maxExactShares - total) {
      return null;
    }
    total += count;
  }
  return total;
}

bool hasBrokerIdentifier(String? value) =>
    value != null &&
    value.isNotEmpty &&
    value.length <= 128 &&
    !_unsafeIdentifier.hasMatch(value) &&
    !_allZeroes.hasMatch(value);

DateTime? brokerDate(String? raw) {
  if (raw == null) return null;
  try {
    return parseTradingDate(raw);
  } on FormatException {
    return null;
  }
}

/// A broker wall clock has no date or zone to infer. Preserve its precision.
String? brokerClockLabel(String raw) {
  if (raw.length > 8) return null;
  final match = RegExp(
    r'^([01][0-9]|2[0-3])(:?)([0-5][0-9])(?:\2([0-5][0-9]))?$',
  ).firstMatch(raw);
  if (match == null) return null;
  return [match[1]!, match[3]!, ?match[4]].join(':');
}
