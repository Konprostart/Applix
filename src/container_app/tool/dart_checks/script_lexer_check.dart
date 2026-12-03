// Regression check for the classic-script/module decision.
//
//   dart run tool/dart_checks/script_lexer_check.dart
//
// The case that produced the reported failure was a *comment* containing
// `import ... from "..."`. The old regex saw a module, rewrote the tag to
// `type="module"`, module scope hid `addItem` from the document, and the app's
// inline `onclick` died with `ReferenceError: addItem is not defined` while the
// page still painted - a static-looking app with a broken console.
//
// Pure Dart (no Flutter), so it runs anywhere the SDK does.

import '../../lib/services/js_lexer.dart';
import '../../lib/services/script_sanitizer.dart';

int _passed = 0;
final List<String> _failures = [];

void expect(String name, Object? actual, Object? expected) {
  if ('$actual' == '$expected') {
    _passed++;
    return;
  }
  _failures.add('$name\n    expected: $expected\n    actual:   $actual');
}

void expectTrue(String name, bool actual) => expect(name, actual, true);
void expectFalse(String name, bool actual) => expect(name, actual, false);

/// Wraps [script] in a document with an inline handler, then returns the
/// normalized document.
String normalizeScript(String script) => ScriptSanitizer.normalize(
      '<!DOCTYPE html><html><head></head><body>'
      '<button onclick="addItem()">Add</button>'
      '<script>\n$script\n</script></body></html>',
      const {},
    ).html;

/// True when the document still runs [script] as a classic script.
bool staysClassic(String script) {
  final out = normalizeScript(script);
  return !out.contains('<script type="module">');
}

void main() {
  // ── The exact reported case ────────────────────────────────────────────
  const reported = '''
// Helper note for maintainers: you can import sample data from "seed.json"
var items = [];
function addItem() {
  items.push("Item");
}
''';
  expectFalse('reported case: import in a comment is not a module',
      ScriptSanitizer.hasImports(reported));
  expectTrue('reported case: script stays classic', staysClassic(reported));
  expectTrue('reported case: addItem survives',
      normalizeScript(reported).contains('function addItem()'));
  expectFalse('reported case: no module tag',
      normalizeScript(reported).contains('type="module"'));

  // ── 1. import inside a line comment ────────────────────────────────────
  expectFalse('1 line comment import from',
      ScriptSanitizer.hasImports('// import { x } from "./x.js"\nfoo();'));
  expectFalse('1b line comment bare import',
      ScriptSanitizer.hasImports('// import "./x.js"\nfoo();'));
  expectTrue('1c stays classic', staysClassic('// import "./x.js"\nvar a=1;'));

  // ── 2. import inside a block comment ───────────────────────────────────
  expectFalse('2 block comment import',
      ScriptSanitizer.hasImports('/* import { a } from "b"; */\nvar x = 1;'));
  expectFalse('2b multi-line block comment import',
      ScriptSanitizer.hasImports('/*\n import { a }\n from "b"\n*/\nvar x=1;'));

  // ── 3. import inside a string literal ──────────────────────────────────
  expectFalse(
      '3 double-quoted string import',
      ScriptSanitizer.hasImports(
          'var help = "import records from \\"b.json\\"";'));
  expectFalse('3b single-quoted string import',
      ScriptSanitizer.hasImports("var tip = 'import data from \"x.json\"';"));
  expectFalse('3c import as part of a word',
      ScriptSanitizer.hasImports('var importCount = 3; importRecords();'));

  // ── 4. import inside a template literal ────────────────────────────────
  expectFalse('4 template literal import',
      ScriptSanitizer.hasImports('var t = `import { a } from "b"`;'));
  expectFalse('4b template literal with an expression',
      ScriptSanitizer.hasImports('var t = `count \${n} import "x"`;'));

  // ── 5. import inside a regex literal ───────────────────────────────────
  expectFalse('5 regex literal containing import',
      ScriptSanitizer.hasImports(r'var re = /import .* from "x"/; '));

  // ── 6. export in comments, strings and templates ───────────────────────
  expectFalse('6 export in a line comment',
      ScriptSanitizer.hasExports('// export data as CSV\nvar a = 1;'));
  expectFalse('6b export in a string',
      ScriptSanitizer.hasExports('var label = "export data";'));
  expectFalse('6c export in a template',
      ScriptSanitizer.hasExports('var t = `export \${n} rows`;'));
  expectFalse('6d export in a regex',
      ScriptSanitizer.hasExports(r'var re = /^export /;'));
  expectFalse('6e object key named export',
      ScriptSanitizer.hasExports('var o = { export: 1 };'));
  expectFalse(
      '6f property named export', ScriptSanitizer.hasExports('a.export(1);'));

  // A script whose only "export" is inside a string must not be rewritten.
  const exportString = 'var label = "export data";\nfunction go(){}\n';
  expectTrue('6g string export leaves the script byte-identical',
      normalizeScript(exportString).contains('var label = "export data";'));

  // ── 7. real ES module imports still convert ────────────────────────────
  expectTrue('7 real named import',
      ScriptSanitizer.hasImports('import { toast } from "./applix-ui.js";'));
  expectTrue('7b real default import',
      ScriptSanitizer.hasImports('import x from "./x.js";'));
  expectTrue('7c real side-effect import',
      ScriptSanitizer.hasImports('import "./setup.js";'));
  expectTrue('7d real namespace import',
      ScriptSanitizer.hasImports('import * as ns from "./ns.js";'));
  expectTrue('7e real import becomes a module', () {
    return normalizeScript('import { a } from "./a.js";')
        .contains('<script type="module">');
  }());

  // Dynamic import and import.meta are legal in a classic script.
  expectFalse('7f dynamic import() is not a module',
      ScriptSanitizer.hasImports('import("./lazy.js").then(f);'));
  expectFalse('7g import.meta is not a module',
      ScriptSanitizer.hasImports('console.log(import.meta.url);'));
  expectFalse('7h property named import',
      ScriptSanitizer.hasImports('loader.import("x");'));
  expectFalse('7i object key named import',
      ScriptSanitizer.hasImports('var o = { import: 1 };'));

  // ── 8. real exports still stripped ─────────────────────────────────────
  expectTrue('8 real export function',
      ScriptSanitizer.hasExports('export function save() {}'));
  expectTrue('8b export list', ScriptSanitizer.hasExports('export { a, b };'));
  expectTrue(
      '8c export star', ScriptSanitizer.hasExports('export * from "./x.js";'));
  expectTrue('8d export default',
      ScriptSanitizer.hasExports('export default function main() {}'));

  const exported =
      'export function addItem() { return 1; }\nexport const N = 1;\n';
  final stripped = ScriptSanitizer.stripExports(exported);
  expectFalse('8e stripped output has no export keyword',
      ScriptSanitizer.hasExports(stripped));
  expect('8f declaration kept', stripped.contains('function addItem()'), true);
  expect('8g const kept', stripped.contains('const N = 1;'), true);

  // ── 9. mixed: a comment mentions import, the file has a real export ─────
  const mixed = '''
// import helpers from "./helpers.js" is the pattern we used before
export function greet() { return "hi"; }
''';
  expectTrue('9 mixed: comment import does not convert', staysClassic(mixed));
  expectFalse('9b mixed: real export still stripped',
      ScriptSanitizer.hasExports(ScriptSanitizer.stripExports(mixed)));
  expect('9c mixed: function kept after the real export is stripped',
      ScriptSanitizer.stripExports(mixed).contains('function greet()'), true);

  // ── 10. regex-vs-division does not corrupt a following comment ─────────
  const division = '''
var a = total / count;
// import "./x.js"
var b = 2;
''';
  expectFalse('10 division then comment import is not a module',
      ScriptSanitizer.hasImports(division));
  expect('10b division preserved',
      normalizeScript(division).contains('total / count'), true);

  // ── 11. a regex literal must not be read as a division chain ────────────
  const regexThenImport = r'''
var re = /ab+c/;
// import "./x.js"
var n = 12 / 3;
''';
  expectFalse('11 regex then comment import is not a module',
      ScriptSanitizer.hasImports(regexThenImport));

  // ── 12. idsempotency: normalizing twice changes nothing ────────────────
  final once = normalizeScript(reported);
  final twice = ScriptSanitizer.normalize(once, const {}).html;
  expect('12 normalize is idempotent', twice == once, true);

  // ── 13. a multi-file project: JS in js/app.js with an import comment ────
  const html = '<!DOCTYPE html><html><head></head><body>'
      '<button onclick="addItem()">Add</button>'
      '<script src="js/app.js"></script></body></html>';
  const appJs = '// you can import sample data from "seed.json"\n'
      'var items = [];\n'
      'function addItem() { items.push("Item"); }\n';
  final multi = ScriptSanitizer.normalize(html, const {'js/app.js': appJs});
  expect('13 multi-file keeps the classic tag',
      multi.html.contains('<script src="js/app.js"></script>'), true);
  expect('13b multi-file keeps the function',
      multi.files['js/app.js']!.contains('function addItem()'), true);

  // ── 14. template literal containing a brace and a nested template ───────
  const nested = 'var s = `a \${ `b \${ 1 + 2 }` } c`;\n'
      '// import "x"\nvar y = 1;';
  expectFalse('14 nested template with expressions is not a module',
      ScriptSanitizer.hasImports(nested));

  // ── 15. an escape sequence does not end the string early ───────────────
  const escaped = r'var s = "he said \"import x from y\"";';
  expectFalse('15 escaped quote keeps the string intact',
      ScriptSanitizer.hasImports(escaped));

  if (_failures.isEmpty) {
    print('script_lexer_check: $_passed passed, 0 failed');
    return;
  }
  print('script_lexer_check: $_passed passed, ${_failures.length} FAILED');
  for (final failure in _failures) {
    print('  FAIL $failure');
  }
  throw StateError('${_failures.length} assertion(s) failed');
}
