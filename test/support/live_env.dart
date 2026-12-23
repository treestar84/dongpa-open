import 'dart:io';

const _buildTimeFredApiKey = String.fromEnvironment('FRED_API_KEY');
const _buildTimeRunFredLiveQa = bool.fromEnvironment('RUN_FRED_LIVE_QA');

bool isFredLiveQaEnabled({Map<String, String>? environment}) {
  if (_buildTimeRunFredLiveQa) return true;
  final value = (environment ?? Platform.environment)['RUN_FRED_LIVE_QA'];
  return _isTruthy(value);
}

Future<String> loadFredApiKeyForLiveQa({File? envFile}) async {
  final buildTimeKey = _buildTimeFredApiKey.trim();
  if (buildTimeKey.isNotEmpty) return buildTimeKey;

  final environmentKey = Platform.environment['FRED_API_KEY']?.trim() ?? '';
  if (environmentKey.isNotEmpty) return environmentKey;

  final file = envFile ?? File('.env');
  if (!await file.exists()) return '';
  final entries = parseDotEnv(await file.readAsString());
  return (entries['FRED_API_KEY'] ?? entries['fred_api_key'] ?? '').trim();
}

Map<String, String> parseDotEnv(String source) {
  final entries = <String, String>{};
  for (final rawLine in source.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final separator = line.indexOf('=');
    if (separator <= 0) continue;
    final key = line.substring(0, separator).trim();
    if (key.isEmpty) continue;
    final rawValue = line.substring(separator + 1).trim();
    entries[key] = _unquote(rawValue);
  }
  return entries;
}

bool _isTruthy(String? value) {
  return switch (value?.trim().toLowerCase()) {
    '1' || 'true' || 'yes' || 'y' || 'on' => true,
    _ => false,
  };
}

String _unquote(String value) {
  if (value.length < 2) return value;
  final first = value.codeUnitAt(0);
  final last = value.codeUnitAt(value.length - 1);
  if ((first == 0x22 && last == 0x22) || (first == 0x27 && last == 0x27)) {
    return value.substring(1, value.length - 1);
  }
  return value;
}
