// Deterministic document repairs. Runs without Flutter:
//   dart run tool/dart_checks/document_repair_check.dart
import '../../lib/services/document_repair.dart';

int _failures = 0;
int _checks = 0;

void check(String name, bool ok, [String? detail]) {
  _checks++;
  if (ok) return;
  _failures++;
  print('FAIL  $name${detail == null ? '' : '  ($detail)'}');
}

void main() {
  // ── kit script injection ──
  const usesKit = '<!DOCTYPE html><html><head><title>t</title></head>'
      '<body><div id="app"></div><script>mountIcons(document);</script></body></html>';
  final withKit = DocumentRepair.ensureKitScript(usesKit);
  check('kit script injected when a helper is used',
      withKit.contains('<script src="applix-ui.js"></script>'), withKit);
  check('injected before the app script',
      withKit.indexOf('applix-ui.js') < withKit.indexOf('mountIcons(document)'));
  check('idempotent', DocumentRepair.ensureKitScript(withKit) == withKit);

  const already = '<html><head><script src="applix-ui.js"></script></head>'
      '<body><script>toast("x")</script></body></html>';
  check('a loaded kit is not loaded twice',
      DocumentRepair.ensureKitScript(already) == already);

  const ownHelper = '<html><head></head><body><script>'
      'function toast(m){console.log(m)} toast("x");</script></body></html>';
  check('an app-defined helper is respected',
      DocumentRepair.ensureKitScript(ownHelper) == ownHelper);

  const noKitUse = '<html><head></head><body><p>hello</p></body></html>';
  check('no injection without a kit call',
      DocumentRepair.ensureKitScript(noKitUse) == noKitUse);

  // ── viewport ──
  const noViewport = '<html><head><title>x</title></head><body></body></html>';
  final v1 = DocumentRepair.ensureViewportCover(noViewport);
  check('viewport meta added', v1.contains('name="viewport"'), v1);
  check('viewport gets viewport-fit=cover', v1.contains('viewport-fit=cover'));
  check('viewport gets user-scalable=no', v1.contains('user-scalable=no'));

  const bare = '<html><head><meta name="viewport" content="width=device-width"></head></html>';
  final v2 = DocumentRepair.ensureViewportCover(bare);
  check('existing viewport is extended, not duplicated',
      'name="viewport"'.allMatches(v2).length == 1, v2);
  check('existing viewport keeps its width', v2.contains('width=device-width'));
  check('existing viewport gains cover', v2.contains('viewport-fit=cover'));

  const good = '<html><head><meta name="viewport" content="width=device-width, '
      'viewport-fit=cover, user-scalable=no"></head></html>';
  check('a correct viewport is untouched',
      DocumentRepair.ensureViewportCover(good) == good);

  // ── theme colour ──
  final t1 = DocumentRepair.ensureThemeColor(noViewport);
  check('theme-color added', t1.contains('name="theme-color"'), t1);
  final t2 = DocumentRepair.ensureThemeColor(
      '<html><head><meta name="theme-color" content="#123456"></head></html>');
  check('an app theme colour is preserved', t2.contains('#123456') &&
      !t2.contains(DocumentRepair.defaultThemeColor));

  // ── root height ──
  final r1 = DocumentRepair.ensureRootHeight(noViewport);
  check('root height added', r1.contains('min-height:100%'), r1);
  final r2 = DocumentRepair.ensureRootHeight(
      '<html><head><style>body{min-height:100vh}</style></head></html>');
  check('an app that sets its own height is untouched', r2 ==
      '<html><head><style>body{min-height:100vh}</style></head></html>');

  // ── whole pass ──
  final all = DocumentRepair.apply(usesKit);
  check('apply adds the kit', all.contains('applix-ui.js'));
  check('apply adds the viewport', all.contains('viewport-fit=cover'));
  check('apply adds the theme colour', all.contains('theme-color'));
  check('apply is idempotent', DocumentRepair.apply(all) == all);
  check('apply keeps the app body', all.contains('mountIcons(document)'));

  // A document without <head> must still be repaired, not corrupted.
  const noHead = '<!DOCTYPE html><html><body><p>x</p><script>donut(1)</script></body></html>';
  final nh = DocumentRepair.apply(noHead);
  check('missing head gets one', nh.contains('<head>'), nh);
  check('missing head keeps the body', nh.contains('<p>x</p>'));
  check('missing head still loads the kit', nh.contains('applix-ui.js'));

  // Fragments must be returned untouched: the parse layer hands the sanitizer
  // partial documents, and wrapping them in a <head> rewrites the app's markup.
  const fragment = '<p>x</p>';
  check('a bare fragment is not restructured',
      DocumentRepair.apply(fragment) == fragment, DocumentRepair.apply(fragment));
  check('a body fragment is not restructured',
      DocumentRepair.apply('<body><p>x</p></body>') == '<body><p>x</p></body>');
  check('a document is repaired', DocumentRepair.apply(
      '<!doctype html><html><head></head><body><p>x</p></body></html>').contains('theme-color'));

  print(_failures == 0
      ? 'document_repair: $_checks/$_checks passing'
      : 'document_repair: $_failures of $_checks FAILED');
  if (_failures != 0) throw StateError('document_repair tests failed');
}
