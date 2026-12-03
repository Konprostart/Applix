/// Generation with continuation: turns a model answer that was cut off by the
/// output-token ceiling into a complete document.
///
/// The provider call itself has a fixed `max_tokens` budget. A professional app
/// (several screens, a design system, CRUD and charts) can exceed it, and the
/// answer then simply stops - mid-tag, mid-statement. The old pipeline accepted
/// that answer as the app, so the installed app died with
/// `SyntaxError: Unexpected end of input`, and the user reported a black screen
/// or a half-built screen.
///
/// This service asks the model to continue from the exact cut-off point, stitches
/// the tail on, and repeats - bounded by [DocumentCompletion.maxContinuations].
/// It has no Flutter dependency, so it is compiled and unit tested in
/// `test/generation_engine_test.dart`.
library;

import '../models/ai_provider.dart';
import 'ai_reply.dart';
import 'document_completion.dart';

class GenerationResult {
  /// The final text. Complete whenever the model produced something complete at
  /// all, even if [complete] is false (a partial document is still better than
  /// an empty screen, and it is reported to the caller).
  final String text;

  /// How many continuation round-trips were made.
  final int continuations;

  /// True when the document passed [DocumentCompletion.isIncomplete] after the
  /// last stitch.
  final bool complete;

  /// Human-readable trace for progress UI and diagnostics.
  final List<String> notes;

  const GenerationResult({
    required this.text,
    required this.continuations,
    required this.complete,
    required this.notes,
  });

  bool get isEmpty => text.trim().isEmpty;
}

class GenerationEngine {
  /// Generates [messages] and continues it until the document is complete.
  ///
  /// [onStage] receives a short status string (shown in the progress card) each
  /// time a continuation starts.
  static Future<GenerationResult> generateDocument({
    required AiProvider provider,
    required String systemPrompt,
    required List<ChatMessage> messages,
    required AiReplyFn call,
    int maxContinuations = DocumentCompletion.maxContinuations,
    void Function(String stage)? onStage,
  }) async {
    final notes = <String>[];
    final first = await call(
      provider: provider,
      systemPrompt: systemPrompt,
      messages: messages,
    );
    var text = first.text;
    var continuations = 0;

    if (!first.truncated && !DocumentCompletion.isIncomplete(text)) {
      return GenerationResult(
        text: text,
        continuations: 0,
        complete: true,
        notes: notes,
      );
    }
    notes.add('answer cut off (${first.finishReason ?? 'token limit'}), '
        'continuing');

    // Each round sends the whole partial document back, so the model continues
    // from the real cut-off point instead of guessing where it stopped.
    while (continuations < maxContinuations) {
      onStage?.call('Completing the app...');
      final next = await call(
        provider: provider,
        systemPrompt: systemPrompt,
        messages: [
          ...messages,
          ChatMessage(role: 'assistant', content: text),
          ChatMessage(
            role: 'user',
            content: DocumentCompletion.continuationInstruction,
          ),
        ],
      );
      final tail = next.text;
      if (tail.trim().isEmpty) {
        notes.add('continuation ${continuations + 1} returned nothing');
        break;
      }
      final stitched = DocumentCompletion.stitch(text, tail);
      if (stitched.length <= text.length) {
        notes.add('continuation ${continuations + 1} added nothing new');
        break;
      }
      text = stitched;
      continuations++;
      if (!next.truncated && !DocumentCompletion.isIncomplete(text)) {
        return GenerationResult(
          text: text,
          continuations: continuations,
          complete: true,
          notes: notes,
        );
      }
      notes.add('still incomplete after continuation $continuations');
    }

    return GenerationResult(
      text: text,
      continuations: continuations,
      complete: !DocumentCompletion.isIncomplete(text),
      notes: notes,
    );
  }
}
