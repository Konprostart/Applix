// Unit tests for DocumentCompletion, the pure part of the truncation fix.
//
// These run without Flutter:
//   dart run tool/dart_checks/document_completion_check.dart
// (see tools/quality/run_dart_tests.sh). The file is plain Dart so the logic can
// be verified in an environment that has no Flutter SDK.
import '../../lib/services/document_completion.dart';

int _failures = 0;
int _checks = 0;

void check(String name, bool ok, [String? detail]) {
  _checks++;
  if (ok) return;
  _failures++;
  print('FAIL  $name${detail == null ? '' : '  ($detail)'}');
}

void main() {
  // ── isIncomplete: what a cut-off answer looks like ──
  const full = '<!DOCTYPE html>\n<html><head><title>x</title></head>'
      '<body><div id="app">hi</div><script>var a=1;</script></body></html>';
  check('complete document is complete', !DocumentCompletion.isIncomplete(full));

  final cut = full.substring(0, full.length - 40);
  check('cut document is incomplete', DocumentCompletion.isIncomplete(cut),
      cut.substring(cut.length - 20));

  check('document without </html> is incomplete',
      DocumentCompletion.isIncomplete('<html><body><p>hi</p>'));
  check('empty answer is not incomplete',
      !DocumentCompletion.isIncomplete(''));
  check('prose is not incomplete',
      !DocumentCompletion.isIncomplete('Here is the app you asked for.'));
  check('balanced json is complete',
      !DocumentCompletion.isIncomplete('{"applix":2,"files":{"index.html":"x"}}'));
  check('unbalanced json is incomplete',
      DocumentCompletion.isIncomplete('{"applix":2,"files":{"index.html":"x"'));
  check('text after the closing tag is tolerated', !DocumentCompletion.isIncomplete(
      '<!DOCTYPE html><html><body>x</body></html>\n\n'));
  check('an unterminated script is incomplete even with </html>',
      DocumentCompletion.isIncomplete(
          '<!DOCTYPE html><html><body>x<script>var a=1;</body></html>'));
  check('a brace inside a string does not fake balance',
      DocumentCompletion.isIncomplete('{"files":{"a":"}"'));

  // ── stitch: overlap handling ──
  final head = '<!DOCTYPE html><html><body><p>one</p>\n<p>two</p>\n<p>thr';
  check('overlapping tail is not duplicated',
      DocumentCompletion.stitch(head, 'two</p>\n<p>three</p>') ==
          '<!DOCTYPE html><html><body><p>one</p>\n<p>two</p>\n<p>three</p>',
      DocumentCompletion.stitch(head, 'two</p>\n<p>three</p>'));

  check('fenced tail is unwrapped',
      DocumentCompletion.stitch('abc\n', '```html\ndef\n```') == 'abc\ndef',
      DocumentCompletion.stitch('abc\n', '```html\ndef\n```'));

  check('prose opener is dropped',
      DocumentCompletion.stitch('abc\n', 'Continuing from where I stopped:\ndef') ==
          'abc\ndef',
      DocumentCompletion.stitch('abc\n', 'Continuing from where I stopped:\ndef'));

  check('empty tail changes nothing',
      DocumentCompletion.stitch('abc', '') == 'abc');
  check('empty head returns the tail',
      DocumentCompletion.stitch('', '<p>x</p>') == '<p>x</p>');

  final stitched = DocumentCompletion.stitch(cut, full.substring(full.length - 40));
  check('stitched document is complete', !DocumentCompletion.isIncomplete(stitched),
      stitched.substring(stitched.length - 40));

  // A tag split across the boundary (the normal case) must join cleanly.
  final mid = '<!DOCTYPE html><html><body><script>function f(){return 1}';
  check('split script joins',
      DocumentCompletion.stitch(mid, ';</script></body></html>') ==
          '<!DOCTYPE html><html><body><script>function f(){return 1};</script></body></html>',
      DocumentCompletion.stitch(mid, ';</script></body></html>'));

  print(_failures == 0
      ? 'document_completion: $_checks/$_checks passing'
      : 'document_completion: $_failures of $_checks FAILED');
  if (_failures != 0) throw StateError('document_completion tests failed');
}
