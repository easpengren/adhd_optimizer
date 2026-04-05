/// API key for Google AI Studio / Gemini (create at https://aistudio.google.com/apikey).
///
/// Build with:
/// `--dart-define=GEMINI_API_KEY=your_key`
class GeminiConfig {
  GeminiConfig._();

  static const String apiKey = String.fromEnvironment(
    'GEMINI_API_KEY',
    defaultValue: '',
  );

  static bool get hasApiKey => apiKey.isNotEmpty;
}
