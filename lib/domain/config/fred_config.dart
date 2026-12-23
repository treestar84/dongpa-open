final class FredConfig {
  const FredConfig({required this.apiKey});

  final String apiKey;

  FredConfig get normalized => FredConfig(apiKey: apiKey.trim());

  bool get isConfigured => normalized.apiKey.isNotEmpty;
}
