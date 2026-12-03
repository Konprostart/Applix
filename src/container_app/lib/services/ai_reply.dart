/// Provider-agnostic AI reply types.
///
/// Kept separate from `ai_service.dart` (which imports Flutter and `http`) so
/// the continuation logic in `generation_engine.dart` stays pure Dart and can be
/// compiled and unit tested without a Flutter SDK.
library;

import '../models/ai_provider.dart';

/// One provider answer plus whether the provider stopped because it ran out of
/// output tokens. Callers that build a document (the app generator) must look at
/// [truncated]: a cut-off answer parses as "an app" and then fails inside the
/// WebView with `SyntaxError: Unexpected end of input`.
class AiReply {
  final String text;
  final bool truncated;
  final String? finishReason;

  /// Provider usage counters, when the provider reports them. Shown in the
  /// collapsible technical panel so a cut-off answer can be diagnosed without
  /// guessing. Never contains credentials.
  final String? usage;

  const AiReply(this.text,
      {this.truncated = false, this.finishReason, this.usage});

  @override
  String toString() => 'AiReply(${text.length} chars, truncated=$truncated)';
}

/// The signature of one provider call. Injectable so the continuation loop can
/// be tested without a network.
typedef AiReplyFn = Future<AiReply> Function({
  required AiProvider provider,
  required String systemPrompt,
  required List<ChatMessage> messages,
});
