// Tests the continuation loop: a model answer cut off by the output-token
// ceiling must be continued and stitched, not shipped as a broken app.
//
// Runs without Flutter (the engine is pure Dart):
//   dart run tool/dart_checks/generation_engine_check.dart
import '../../lib/models/ai_provider.dart';
import '../../lib/services/ai_reply.dart';
import '../../lib/services/generation_engine.dart';

int _failures = 0;
int _checks = 0;

void check(String name, bool ok, [String? detail]) {
  _checks++;
  if (ok) return;
  _failures++;
  print('FAIL  $name${detail == null ? '' : '  ($detail)'}');
}

AiProvider _provider() =>
    AiProvider(id: 'openrouter', name: 'test', baseUrl: 'https://example.test');

Future<GenerationResult> _run(
  AiReply Function(int call) answer, {
  int maxContinuations = 3,
}) {
  var calls = 0;
  return GenerationEngine.generateDocument(
    provider: _provider(),
    systemPrompt: 'system',
    messages: [ChatMessage(role: 'user', content: 'build it')],
    maxContinuations: maxContinuations,
    call: ({required provider, required systemPrompt, required messages}) async {
      calls++;
      lastCallCount = calls;
      return answer(calls);
    },
  );
}

int lastCallCount = 0;

Future<void> main() async {
  const full = '<!DOCTYPE html><html><body><p>a</p>\n<p>b</p>\n</body></html>';
  const cut = '<!DOCTYPE html><html><body><p>a</p>\n<p>b</p>';

  // A complete answer must not trigger an extra round-trip.
  lastCallCount = 0;
  var r = await _run((_) => const AiReply(full, finishReason: 'stop'));
  check('complete answer makes one call', lastCallCount == 1, '$lastCallCount');
  check('complete answer is complete', r.complete && r.text == full);

  // A truncated answer is continued and the document becomes whole.
  r = await _run((call) => call == 1
      ? const AiReply(cut, truncated: true, finishReason: 'length')
      : const AiReply('\n</body></html>', finishReason: 'stop'));
  check('truncated answer becomes complete', r.complete, r.notes.join(';'));
  check('truncated answer stitches exactly', r.text == full, r.text);
  check('one continuation used', r.continuations == 1 && lastCallCount == 2,
      '${r.continuations}/${lastCallCount}');

  // A model that keeps being cut off is bounded, never an infinite loop.
  r = await _run(
    (call) => call == 1
        ? const AiReply('<!DOCTYPE html><html><body>\n<div>b1</div>',
            truncated: true, finishReason: 'length')
        : AiReply('<div>b$call</div>\n', truncated: true, finishReason: 'length'),
    maxContinuations: 2,
  );
  check('continuations are bounded', lastCallCount == 3, '$lastCallCount');
  check('an unfinished document is reported as incomplete', !r.complete);
  check('the partial document is still returned', r.text.contains('b3'));

  // A model that repeats itself stops instead of growing duplicates.
  lastCallCount = 0;
  r = await _run((_) => const AiReply('<html><body>x',
      truncated: true, finishReason: 'length'));
  check('a repeating continuation stops early', lastCallCount <= 2, '$lastCallCount');

  // An empty continuation stops.
  lastCallCount = 0;
  r = await _run((_) => const AiReply('', truncated: true, finishReason: 'length'));
  check('an empty continuation stops', lastCallCount <= 2, '$lastCallCount');

  // A JSON project answer is continued on brace balance.
  r = await _run((call) => call == 1
      ? const AiReply('{"applix":2,"files":{"index.html":"x"',
          truncated: true, finishReason: 'length')
      : const AiReply('}}', finishReason: 'stop'));
  check('json project is completed', r.complete, r.text);

  print(_failures == 0
      ? 'generation_engine: $_checks/$_checks passing'
      : 'generation_engine: $_failures of $_checks FAILED');
  if (_failures != 0) throw StateError('generation_engine tests failed');
}
