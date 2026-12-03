// Tests the continuation loop: a model answer cut off by the output-token
// ceiling must be continued and stitched, not shipped as a broken app - and a
// provider failure mid-way must never discard the work already generated.
//
// Runs without Flutter (the engine is pure Dart):
//   dart run tool/dart_checks/generation_engine_check.dart
import 'dart:async';
import 'dart:io';

import '../../lib/models/ai_provider.dart';
import '../../lib/services/ai_reply.dart';
import '../../lib/services/document_completion.dart';
import '../../lib/services/generation_engine.dart';
import '../../lib/services/provider_limits.dart';

int _failures = 0;
int _checks = 0;

void check(String name, bool ok, [String? detail]) {
  _checks++;
  if (ok) return;
  _failures++;
  print('FAIL  $name${detail == null ? '' : '  ($detail)'}');
}

AiProvider _provider({String id = 'openrouter'}) =>
    AiProvider(id: id, name: 'test', baseUrl: 'https://example.test');

/// Runs the engine with a canned per-call answer. A thrown [error] from [answer]
/// simulates a provider/network failure on that call.
Future<GenerationResult> _run(
  AiReply Function(int call) answer, {
  int maxContinuations = DocumentCompletion.maxContinuations,
  bool Function()? isCancelled,
  String providerId = 'openrouter',
}) {
  var calls = 0;
  return GenerationEngine.generateDocument(
    provider: _provider(id: providerId),
    systemPrompt: 'system',
    messages: [ChatMessage(role: 'user', content: 'build it')],
    maxContinuations: maxContinuations,
    isCancelled: isCancelled,
    call: (
        {required provider, required systemPrompt, required messages}) async {
      calls++;
      lastCallCount = calls;
      return answer(calls);
    },
  );
}

int lastCallCount = 0;

const _full = '<!DOCTYPE html><html><body><p>a</p>\n<p>b</p>\n</body></html>';
const _cut = '<!DOCTYPE html><html><body><p>a</p>\n<p>b</p>';

Future<void> main() async {
  // ── 1. normal completed response ──
  lastCallCount = 0;
  var r = await _run((_) => const AiReply(_full, finishReason: 'stop'));
  check('normal: one call', lastCallCount == 1, '$lastCallCount');
  check('normal: complete', r.complete && r.text == _full);
  check('normal: no failure', r.failure == GenerationFailure.none);
  check('normal: isUsable', r.isUsable);

  // ── 2. Anthropic max_tokens termination ──
  r = await _run(
      (call) => call == 1
          ? const AiReply(_cut, truncated: true, finishReason: 'max_tokens')
          : const AiReply('\n</body></html>', finishReason: 'end_turn'),
      providerId: 'anthropic');
  check('anthropic: continued to completion', r.complete, r.notes.join(';'));
  check('anthropic: stitched exactly', r.text == _full, r.text);
  check('anthropic: one continuation',
      r.continuations == 1 && lastCallCount == 2, '$lastCallCount');

  // ── 3. OpenAI-compatible `length` termination ──
  r = await _run(
      (call) => call == 1
          ? const AiReply(_cut, truncated: true, finishReason: 'length')
          : const AiReply('\n</body></html>', finishReason: 'stop'),
      providerId: 'openai_compatible');
  check('openai-compatible: continued to completion', r.complete);
  check('openai-compatible: stitched exactly', r.text == _full, r.text);

  // ── 4. OpenRouter termination ──
  r = await _run((call) => call == 1
      ? const AiReply(_cut, truncated: true, finishReason: 'length')
      : const AiReply('\n</body></html>', finishReason: 'stop'));
  check('openrouter: continued to completion', r.complete);

  // ── 5. several continuations before success ──
  const part1 = '<!DOCTYPE html><html><body><div>one</div>';
  const part2 = '\n<div>two</div>';
  lastCallCount = 0;
  r = await _run((call) {
    if (call == 1) {
      return const AiReply(part1, truncated: true, finishReason: 'length');
    }
    if (call == 2) {
      return const AiReply(part2, truncated: true, finishReason: 'length');
    }
    return const AiReply('\n</body></html>', finishReason: 'stop');
  });
  check('multi-continuation: complete', r.complete, r.notes.join(';'));
  check(
      'multi-continuation: count', r.continuations == 2, '${r.continuations}');
  check(
      'multi-continuation: content preserved in order',
      r.text.indexOf('one') < r.text.indexOf('two') &&
          r.text.endsWith('</html>'),
      r.text);

  // ── 6. a continuation that is itself cut off ──
  r = await _run(
    (call) => call == 1
        ? const AiReply('<!DOCTYPE html><html><body>\n<div>b1</div>',
            truncated: true, finishReason: 'length')
        : AiReply('<div>b$call</div>\n',
            truncated: true, finishReason: 'length'),
    maxContinuations: 2,
  );
  check('cut continuation: bounded', lastCallCount == 3, '$lastCallCount');
  check('cut continuation: reported incomplete', !r.complete);
  check('cut continuation: partial kept', r.text.contains('b3'));
  check('cut continuation: failure is budgetExhausted',
      r.failure == GenerationFailure.budgetExhausted, r.failureLabel);

  // ── 7. network interruption during a continuation ──
  r = await _run((call) {
    if (call == 1) {
      return const AiReply(_cut, truncated: true, finishReason: 'length');
    }
    throw const SocketException('Connection reset by peer');
  });
  check('network: classified', r.failure == GenerationFailure.network,
      r.failureLabel);
  check('network: generated prefix is preserved', r.text == _cut, r.text);
  check('network: not complete', !r.complete && !r.isUsable);

  // ── 8. timeout, then recovery on a fresh run ──
  r = await _run((call) {
    if (call == 1) {
      return const AiReply(_cut, truncated: true, finishReason: 'length');
    }
    throw TimeoutException('timeout');
  });
  check('timeout: classified', r.failure == GenerationFailure.timeout,
      r.failureLabel);
  check('timeout: prefix preserved', r.text == _cut);
  final recovered = await _run((call) => call == 1
      ? const AiReply(_cut, truncated: true, finishReason: 'length')
      : const AiReply('\n</body></html>', finishReason: 'stop'));
  check('timeout: a retry then succeeds',
      recovered.complete && recovered.text == _full);

  // ── 9. malformed provider response ──
  r = await _run((_) => const AiReply('', finishReason: 'stop'));
  check('malformed: empty answer is not complete', !r.isUsable);
  check('malformed: classified', r.failure == GenerationFailure.malformed,
      r.failureLabel);

  final badJson = await GenerationEngine.generateDocument(
    provider: _provider(),
    systemPrompt: 's',
    messages: [ChatMessage(role: 'user', content: 'x')],
    call: (
        {required provider, required systemPrompt, required messages}) async {
      throw const FormatException('Unexpected end of JSON input');
    },
  );
  check('malformed: FormatException classified',
      badJson.failure == GenerationFailure.malformed, badJson.failureLabel);

  // ── 10. duplicate content across a continuation boundary ──
  const head = '<!DOCTYPE html><html><body><p>alpha</p>\n<p>beta</p>';
  r = await _run((call) {
    if (call == 1) {
      return const AiReply(head, truncated: true, finishReason: 'length');
    }
    // The model repeats the last 30 characters before closing the document.
    return AiReply('${head.substring(head.length - 30)}</body></html>',
        finishReason: 'stop');
  });
  check('duplicate: overlap is not repeated',
      '\n' != r.text && r.text.split('<p>beta</p>').length == 2, r.text);
  check('duplicate: complete after dedupe', r.complete);

  // ── 11. provider refusal / non-recoverable error ──
  r = await _run((call) => call == 1
      ? const AiReply(_cut, truncated: true, finishReason: 'length')
      : const AiReply('The document is already complete.',
          finishReason: 'stop'));
  check('refusal: classified', r.failure == GenerationFailure.refusal,
      r.failureLabel);
  check('refusal: prose never spliced into the document',
      !r.text.contains('already complete'), r.text);
  check('refusal: prefix preserved', r.text == _cut);

  // ── 11b. a refusal on an already-complete document is success, not failure ──
  r = await _run((call) => call == 1
      ? const AiReply('$_full\n```', truncated: true, finishReason: 'length')
      : const AiReply('The document is already complete.'));
  check('refusal on a complete document is not an error', r.complete,
      r.failureLabel);
  check('a complete fenced answer with a truncation flag makes one call',
      lastCallCount == 1, '$lastCallCount');

  // ── 12. maximum continuation limit reached ──
  lastCallCount = 0;
  r = await _run(
    (call) => call == 1
        ? const AiReply('<!DOCTYPE html><html><body>\n<div>step1</div>',
            truncated: true, finishReason: 'length')
        : AiReply('<div>step$call</div>\n',
            truncated: true, finishReason: 'length'),
    maxContinuations: 3,
  );
  check('max limit: first call plus three continuations', lastCallCount == 4,
      '$lastCallCount');
  check('max limit: budgetExhausted',
      r.failure == GenerationFailure.budgetExhausted);
  check('max limit: every chunk kept', r.text.contains('step4'), r.text);

  // ── 13. incomplete HTML must not be usable (the build gate input) ──
  final stuck = await _run((call) => call == 1
      ? const AiReply('<html><body><script>function a(){',
          truncated: true, finishReason: 'length')
      : const AiReply('var x=1;'));
  check('incomplete: never usable', !stuck.isUsable);
  check('incomplete: document stays incomplete',
      DocumentCompletion.isIncomplete(stuck.text));

  // ── 14. user cancellation is not a provider failure ──
  var seen = 0;
  final cancelled = await GenerationEngine.generateDocument(
    provider: _provider(),
    systemPrompt: 's',
    messages: [ChatMessage(role: 'user', content: 'x')],
    isCancelled: () => ++seen > 1,
    call: (
            {required provider,
            required systemPrompt,
            required messages}) async =>
        const AiReply(_cut, truncated: true, finishReason: 'length'),
  );
  check('cancel: classified as cancelled',
      cancelled.failure == GenerationFailure.cancelled, cancelled.failureLabel);
  check('cancel: no extra provider call after cancel', seen == 2, '$seen');
  check('cancel: prefix preserved', cancelled.text == _cut);

  // ── 15. a complete fenced answer makes exactly one call (the P0 regression) ──
  lastCallCount = 0;
  r = await _run((_) => AiReply('```html\n$_full\n```', finishReason: 'stop'));
  check(
      'fenced complete answer: one call', lastCallCount == 1, '$lastCallCount');
  check('fenced complete answer: complete', r.complete);

  // ── 16. diagnostics are recorded for the technical panel ──
  final lines = <String>[];
  await GenerationEngine.generateDocument(
    provider: _provider(),
    systemPrompt: 's',
    messages: [ChatMessage(role: 'user', content: 'x')],
    onDiagnostic: lines.add,
    call: (
            {required provider,
            required systemPrompt,
            required messages}) async =>
        const AiReply(_cut, truncated: true, finishReason: 'length'),
  );
  check('diagnostics: provider calls are logged',
      lines.any((l) => l.contains('call 1')), lines.join(' | '));
  check('diagnostics: finish reason is logged',
      lines.any((l) => l.contains('finish=length')), lines.join(' | '));

  // ── 17. provider token ceilings ──
  check('limits: anthropic 16000',
      ProviderLimits.maxTokensFor(_provider(id: 'anthropic')) == 16000);
  check('limits: openrouter 16000',
      ProviderLimits.maxTokensFor(_provider(id: 'openrouter')) == 16000);
  check('limits: openai-compatible 8000',
      ProviderLimits.maxTokensFor(_provider(id: 'openai_compatible')) == 8000);
  ProviderLimits.maxTokensOverride = 12000;
  check('limits: override wins',
      ProviderLimits.maxTokensFor(_provider(id: 'openai_compatible')) == 12000);
  ProviderLimits.maxTokensOverride = null;

  // ── 18. finish-reason vocabulary per provider ──
  for (final reason in [
    'length',
    'max_tokens',
    'max_output_tokens',
    'model_context_window_exceeded',
    'LENGTH',
  ]) {
    check('finish reason "$reason" means truncated',
        ProviderLimits.isTruncatedFinishReason(reason));
  }
  for (final reason in ['stop', 'end_turn', '', null, 'content_filter']) {
    check('finish reason "$reason" is not truncation',
        !ProviderLimits.isTruncatedFinishReason(reason));
  }
  check(
      'token-limit rejection is detected',
      ProviderLimits.isTokenLimitRejection(
          400, '{"error":"max_tokens is too large"}'));
  check('an unrelated 400 is not a token-limit rejection',
      !ProviderLimits.isTokenLimitRejection(400, '{"error":"bad model"}'));
  check(
      'usage is read from a provider body',
      ProviderLimits.usageFrom({
            'usage': {'input_tokens': 10, 'output_tokens': 20}
          }) ==
          'in=10, out=20');
  check('usage is absent when the provider omits it',
      ProviderLimits.usageFrom({'choices': []}) == null);

  print(_failures == 0
      ? 'generation_engine: $_checks/$_checks passing'
      : 'generation_engine: $_failures of $_checks FAILED');
  if (_failures != 0) throw StateError('generation_engine tests failed');
}
