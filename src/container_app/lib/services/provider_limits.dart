/// Provider-agnostic request limits and completion signals.
///
/// Kept free of Flutter and `http` imports so the exact rules that decide
/// "was this answer cut off?" and "how many output tokens may I ask for?" can be
/// compiled and tested without a Flutter SDK
/// (`tool/dart_checks/provider_limits_check.dart`).
///
/// Every supported provider reports completion differently:
///
/// | provider            | field          | cut-off value            |
/// |---------------------|----------------|--------------------------|
/// | Anthropic           | `stop_reason`  | `max_tokens`             |
/// | OpenRouter          | `finish_reason`| `length`                 |
/// | OpenAI-compatible   | `finish_reason`| `length`                 |
/// | some gateways       | either         | `model_context_window_exceeded` |
library;

import '../models/ai_provider.dart';

class ProviderLimits {
  /// Output-token ceiling for one generation request.
  ///
  /// The ceiling only decides how many continuation round-trips a large app
  /// needs; it must never be so high that the provider rejects the request
  /// outright. Anthropic and OpenRouter accept 16000. OpenAI-compatible servers
  /// (Ollama, LM Studio, vLLM) commonly cap output at 4k-8k and reject anything
  /// above their context window with HTTP 400 instead of truncating, so they get
  /// a smaller default.
  static int? maxTokensOverride;

  /// Provider default when no override is set.
  static int maxTokensFor(AiProvider provider) {
    final override = maxTokensOverride;
    if (override != null && override > 0) return override;
    switch (provider.id) {
      case 'anthropic':
        return 16000;
      case 'openrouter':
        return 16000;
      case 'openai_compatible':
        return 8000;
      default:
        return 8000;
    }
  }

  /// The smaller budget used once when a server rejects the requested
  /// `max_tokens` as too large.
  static const int fallbackMaxTokens = 4096;

  /// True when a provider finish/stop reason means the answer was cut off.
  ///
  /// A provider that reports none of these values is treated as finished; the
  /// document-shape check in [DocumentCompletion] is the second line of defence.
  static bool isTruncatedFinishReason(String? reason) {
    final value = (reason ?? '').trim().toLowerCase();
    if (value.isEmpty) return false;
    return value == 'length' ||
        value == 'max_tokens' ||
        value == 'max_output_tokens' ||
        value == 'max_tokens_exceeded' ||
        value == 'model_context_window_exceeded' ||
        value == 'truncated';
  }

  /// True when an HTTP error looks like "max_tokens is too large".
  ///
  /// Some OpenAI-compatible servers answer 400/422 instead of truncating, which
  /// used to surface as a hard failure before any text was produced.
  static bool isTokenLimitRejection(int statusCode, String body) {
    if (statusCode != 400 && statusCode != 422) return false;
    final lower = body.toLowerCase();
    return lower.contains('max_tokens') ||
        lower.contains('max_completion_tokens') ||
        lower.contains('max output tokens') ||
        lower.contains('num_predict');
  }

  /// Reads `usage` counters into one short diagnostic string.
  ///
  /// Only token counts: never headers, keys or prompt content.
  static String? usageFrom(Object? data) {
    if (data is! Map) return null;
    final usage = data['usage'];
    if (usage is! Map) return null;
    final input = usage['input_tokens'] ?? usage['prompt_tokens'];
    final output = usage['output_tokens'] ?? usage['completion_tokens'];
    if (input == null && output == null) return null;
    return 'in=${input ?? '?'}, out=${output ?? '?'}';
  }
}
