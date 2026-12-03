/// Generation with continuation: turns a model answer that was cut off by the
/// output-token ceiling into a complete document.
///
/// The provider call itself has a fixed `max_tokens` budget. A professional app
/// (several screens, a design system, CRUD and charts) can exceed it, and the
/// answer then simply stops - mid-tag, mid-statement. An older pipeline accepted
/// that answer as the app, so the installed app died with
/// `SyntaxError: Unexpected end of input`, and the user reported a black screen
/// or a half-built screen.
///
/// This service asks the model to continue from the exact cut-off point, stitches
/// the tail on, and repeats - bounded by [DocumentCompletion.maxContinuations].
/// It has no Flutter dependency, so it is compiled and unit tested in
/// `tool/dart_checks/generation_engine_check.dart`.
///
/// Two rules keep it honest:
///
///   * **Nothing already generated is discarded.** A network error, a timeout or
///     a refusal during a continuation returns the text produced so far, with a
///     [GenerationFailure] describing why it stopped. Throwing the accepted
///     prefix away would waste minutes of generation and is what made "it was
///     interrupted halfway" unrecoverable.
///   * **A refusal is never spliced into the document.** If the model answers
///     "The document is already complete." the tail is rejected and the head is
///     kept intact.
library;

import 'dart:async';
import 'dart:io';

import '../models/ai_provider.dart';
import 'ai_reply.dart';
import 'document_completion.dart';

/// Why generation stopped early. [none] means it produced a complete document.
enum GenerationFailure {
  none,

  /// The user cancelled. Never shown as an error.
  cancelled,

  /// The answer was still incomplete after the continuation budget was spent.
  budgetExhausted,

  /// The provider/network failed (socket, DNS, TLS, HTTP 5xx, ...).
  network,

  /// A request exceeded its timeout.
  timeout,

  /// The provider answered with something unusable (no text, bad JSON, ...).
  malformed,

  /// The model declined to continue or to produce the app.
  refusal,
}

class GenerationResult {
  /// The final text. Complete whenever the model produced something complete at
  /// all, even if [complete] is false.
  final String text;

  /// How many continuation round-trips were made.
  final int continuations;

  /// True when the document passed [DocumentCompletion.isIncomplete] after the
  /// last stitch.
  final bool complete;

  /// Why generation stopped. [GenerationFailure.none] when [complete] is true.
  final GenerationFailure failure;

  /// Human-readable trace for the progress UI and the technical panel.
  final List<String> notes;

  /// The provider finish reasons, in call order, for diagnostics.
  final List<String> finishReasons;

  /// Total provider round-trips (first call plus continuations).
  final int calls;

  const GenerationResult({
    required this.text,
    required this.continuations,
    required this.complete,
    required this.notes,
    this.failure = GenerationFailure.none,
    this.finishReasons = const [],
    this.calls = 1,
  });

  bool get isEmpty => text.trim().isEmpty;

  /// True when the caller may hand [text] to the parser. A refused or malformed
  /// answer is still returned in [text] for recovery, but must not become an app.
  bool get isUsable => complete && failure == GenerationFailure.none;

  /// A short, user-facing explanation for the technical panel.
  String get failureLabel {
    switch (failure) {
      case GenerationFailure.none:
        return 'completed';
      case GenerationFailure.cancelled:
        return 'cancelled by the user';
      case GenerationFailure.budgetExhausted:
        return 'still incomplete after $continuations continuation(s)';
      case GenerationFailure.network:
        return 'the provider connection failed';
      case GenerationFailure.timeout:
        return 'the provider request timed out';
      case GenerationFailure.malformed:
        return 'the provider returned an unusable answer';
      case GenerationFailure.refusal:
        return 'the model declined to continue';
    }
  }

  @override
  String toString() => 'GenerationResult(${text.length} chars, '
      'calls=$calls, continuations=$continuations, complete=$complete, '
      'failure=${failure.name})';
}

class GenerationEngine {
  /// Generates [messages] and continues it until the document is complete.
  ///
  /// [onStage] receives a short status string each time a continuation starts.
  /// [onDiagnostic] receives one line per provider round-trip, for the collapsible
  /// technical panel. [isCancelled] is polled between calls so a user cancel stops
  /// the loop instead of starting another expensive request.
  static Future<GenerationResult> generateDocument({
    required AiProvider provider,
    required String systemPrompt,
    required List<ChatMessage> messages,
    required AiReplyFn call,
    int maxContinuations = DocumentCompletion.maxContinuations,
    void Function(String stage)? onStage,
    void Function(String line)? onDiagnostic,
    bool Function()? isCancelled,
  }) async {
    final notes = <String>[];
    final reasons = <String>[];
    var text = '';
    var continuations = 0;
    var calls = 0;

    void diagnostic(String line) {
      notes.add(line);
      onDiagnostic?.call(line);
    }

    // ── first call ──
    AiReply first;
    try {
      calls++;
      first = await call(
        provider: provider,
        systemPrompt: systemPrompt,
        messages: messages,
      );
    } catch (error, stack) {
      final failure = classifyError(error);
      diagnostic('provider call 1 failed (${failure.name}): $error');
      return GenerationResult(
        text: text,
        continuations: 0,
        complete: false,
        failure: failure,
        notes: notes,
        calls: calls,
      );
    }
    text = first.text;
    reasons.add(first.finishReason ?? '');
    diagnostic('call 1: ${first.text.length} chars, '
        'finish=${first.finishReason ?? 'n/a'}, truncated=${first.truncated}'
        '${first.usage == null ? '' : ', tokens=${first.usage}'}');

    if (isCancelled?.call() ?? false) {
      return GenerationResult(
        text: text,
        continuations: 0,
        complete: false,
        failure: GenerationFailure.cancelled,
        notes: notes,
        finishReasons: reasons,
        calls: calls,
      );
    }

    if (text.trim().isEmpty) {
      diagnostic('the provider returned no text');
      return GenerationResult(
        text: text,
        continuations: 0,
        complete: false,
        failure: GenerationFailure.malformed,
        notes: notes,
        finishReasons: reasons,
        calls: calls,
      );
    }

    if (!_needsContinuation(first, text)) {
      return GenerationResult(
        text: text,
        continuations: 0,
        complete: true,
        notes: notes,
        finishReasons: reasons,
        calls: calls,
      );
    }
    diagnostic('answer cut off (${first.finishReason ?? 'token limit'}), '
        'continuing');

    // Each round sends the whole partial document back, so the model continues
    // from the real cut-off point instead of guessing where it stopped.
    while (continuations < maxContinuations) {
      if (isCancelled?.call() ?? false) {
        diagnostic('cancelled before continuation ${continuations + 1}');
        return GenerationResult(
          text: text,
          continuations: continuations,
          complete: false,
          failure: GenerationFailure.cancelled,
          notes: notes,
          finishReasons: reasons,
          calls: calls,
        );
      }
      onStage?.call('Completing the app...');
      AiReply next;
      try {
        calls++;
        next = await call(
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
      } catch (error) {
        // Keep everything generated so far. The caller can still recover it.
        final failure = classifyError(error);
        diagnostic('continuation ${continuations + 1} failed '
            '(${failure.name}): $error');
        return GenerationResult(
          text: text,
          continuations: continuations,
          complete: false,
          failure: failure,
          notes: notes,
          finishReasons: reasons,
          calls: calls,
        );
      }
      reasons.add(next.finishReason ?? '');
      diagnostic('call ${calls}: ${next.text.length} chars, '
          'finish=${next.finishReason ?? 'n/a'}, truncated=${next.truncated}'
          '${next.usage == null ? '' : ', tokens=${next.usage}'}');

      final tail = next.text;
      if (tail.trim().isEmpty) {
        diagnostic('continuation ${continuations + 1} returned nothing');
        return GenerationResult(
          text: text,
          continuations: continuations,
          complete: false,
          failure: GenerationFailure.malformed,
          notes: notes,
          finishReasons: reasons,
          calls: calls,
        );
      }
      if (DocumentCompletion.isRefusal(tail)) {
        // The model says there is nothing to add. If the head is genuinely
        // complete this is a success; otherwise it is a refusal to help.
        final headComplete = !DocumentCompletion.isIncomplete(text);
        diagnostic(headComplete
            ? 'the model declined to continue; the document was already complete'
            : 'the model declined to continue');
        return GenerationResult(
          text: text,
          continuations: continuations,
          complete: headComplete,
          failure:
              headComplete ? GenerationFailure.none : GenerationFailure.refusal,
          notes: notes,
          finishReasons: reasons,
          calls: calls,
        );
      }

      final stitched = DocumentCompletion.stitch(text, tail);
      if (stitched.length <= text.length) {
        diagnostic('continuation ${continuations + 1} added nothing new');
        return GenerationResult(
          text: text,
          continuations: continuations,
          complete: !DocumentCompletion.isIncomplete(text),
          failure: GenerationFailure.budgetExhausted,
          notes: notes,
          finishReasons: reasons,
          calls: calls,
        );
      }
      text = stitched;
      continuations++;
      if (!_needsContinuation(next, text)) {
        return GenerationResult(
          text: text,
          continuations: continuations,
          complete: true,
          notes: notes,
          finishReasons: reasons,
          calls: calls,
        );
      }
      diagnostic('still incomplete after continuation $continuations');
    }

    final complete = !DocumentCompletion.isIncomplete(text);
    return GenerationResult(
      text: text,
      continuations: continuations,
      complete: complete,
      failure:
          complete ? GenerationFailure.none : GenerationFailure.budgetExhausted,
      notes: notes,
      finishReasons: reasons,
      calls: calls,
    );
  }

  /// True when generation must continue.
  ///
  /// The **document shape** decides, not the provider flag: `stop_reason` is
  /// `length` for an answer that was cut inside a trailing comment and `stop`
  /// for one cut mid-script on a gateway that reports late. Structure is the
  /// only reliable signal, so the provider flag is used only when the shape is
  /// unrecognised (a preamble or prose that may hide a truncated JSON block).
  static bool _needsContinuation(AiReply reply, String text) {
    if (DocumentCompletion.isIncomplete(text)) return true;
    if (!reply.truncated) return false;
    final kind = DocumentCompletion.classify(
        DocumentCompletion.stripWrappingFence(text.trim()));
    return kind == answerKind.other;
  }

  /// Maps a thrown error to a [GenerationFailure].
  ///
  /// The distinction matters to the user: a timeout is worth retrying with the
  /// same settings, a malformed answer is not, and a cancelled run is not an
  /// error at all.
  static GenerationFailure classifyError(Object error) {
    if (error is GenerationCancelled) return GenerationFailure.cancelled;
    if (error is TimeoutException) return GenerationFailure.timeout;
    if (error is SocketException) return GenerationFailure.network;
    if (error is HttpException) return GenerationFailure.network;
    if (error is FormatException) return GenerationFailure.malformed;
    final message = error.toString().toLowerCase();
    if (message.contains('timed out') || message.contains('timeout')) {
      return GenerationFailure.timeout;
    }
    if (message.contains('socketexception') ||
        message.contains('connection') ||
        message.contains('network') ||
        message.contains('handshake') ||
        message.contains('certificate')) {
      return GenerationFailure.network;
    }
    if (message.contains('empty response') ||
        message.contains('no text content') ||
        message.contains('unexpected response') ||
        message.contains('malformed') ||
        message.contains('not valid json')) {
      return GenerationFailure.malformed;
    }
    if (message.contains('refus') ||
        message.contains('declin') ||
        message.contains('cannot assist') ||
        message.contains('unable to help')) {
      return GenerationFailure.refusal;
    }
    return GenerationFailure.network;
  }
}

/// Thrown when generation is cancelled by the user.
class GenerationCancelled implements Exception {
  const GenerationCancelled();

  @override
  String toString() => 'Generation cancelled';
}
