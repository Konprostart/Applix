// Regression tests for the classic-script vs ES-module decision.
//
// The failure these tests exist for: a generated app contained the comment
// `// restore: import records from "backup.json"`. `ScriptSanitizer.hasImports`
// searched the raw text with a regex, matched, and rewrote the tag to
// `<script type="module">`. Module scope then hid `addItem` from the document,
// so `onclick="addItem()"` threw `ReferenceError: addItem is not defined`. The
// page still painted - it looked like a static screenshot with a broken console.
//
// Every case here fails against the old regex implementation.

import 'package:applix/services/js_lexer.dart';
import 'package:applix/services/script_sanitizer.dart';
import 'package:flutter_test/flutter_test.dart';

/// Wraps [script] in a document whose inline handler calls `addItem`.
String normalizeInline(String script) => ScriptSanitizer.normalize(
      '<!DOCTYPE html><html><head></head><body>'
      '<button onclick="addItem()">Add</button>'
      '<script>\n$script\n</script></body></html>',
      const {},
    ).html;

bool staysClassic(String script) =>
    !normalizeInline(script).contains('<script type="module">');

void main() {
  group('the exact reported case', () {
    const reported = '''
// Helper note for maintainers: you can import sample data from "seed.json"
var items = [];
function addItem() {
  items.push("Item");
}
''';

    test('an import in a comment is not an ES module', () {
      expect(ScriptSanitizer.hasImports(reported), isFalse);
    });

    test('the script stays classic', () {
      expect(staysClassic(reported), isTrue);
    });

    test('addItem remains reachable by the inline handler', () {
      final out = normalizeInline(reported);
      expect(out, contains('function addItem()'));
      expect(out, contains('try{window.addItem = addItem;}'));
      expect(out, isNot(contains('type="module"')));
    });
  });

  group('comments', () {
    test('a line comment with a full import statement is not a module', () {
      expect(
          ScriptSanitizer.hasImports('// import { x } from "./x.js"\nfoo();'),
          isFalse);
      expect(ScriptSanitizer.hasImports('// import "./x.js"\nfoo();'), isFalse);
    });

    test('a block comment with an import statement is not a module', () {
      expect(
          ScriptSanitizer.hasImports(
              '/* import { a } from "b"; */\nvar x = 1;'),
          isFalse);
      expect(
          ScriptSanitizer.hasImports(
              '/*\n import { a }\n from "b"\n*/\nvar x = 1;'),
          isFalse);
    });

    test('an export mentioned in a comment is not an export', () {
      expect(ScriptSanitizer.hasExports('// export data as CSV\nvar a = 1;'),
          isFalse);
    });
  });

  group('string literals', () {
    test('a double-quoted string is not a module', () {
      expect(
          ScriptSanitizer.hasImports(
              'var help = "import records from \\"b.json\\"";'),
          isFalse);
    });

    test('a single-quoted string is not a module', () {
      expect(
          ScriptSanitizer.hasImports(
              "var tip = 'import data from \"x.json\"';"),
          isFalse);
    });

    test('an escaped quote does not end the string early', () {
      expect(
          ScriptSanitizer.hasImports(r'var s = "he said \"import x from y\"";'),
          isFalse);
    });

    test('an export inside a string is not an export', () {
      expect(ScriptSanitizer.hasExports('var label = "export data";'), isFalse);
    });

    test('a module code sample inside a string is still not a module', () {
      const code = 'var sample = "export function x() {}";\n'
          'function y() {}';
      final out = ScriptSanitizer.stripExports(code);
      expect(out, contains('"export function x() {}"'));
      expect(out, contains('function y() {}'));
    });
  });

  group('template literals', () {
    test('a template literal is not a module', () {
      expect(ScriptSanitizer.hasImports('var t = `import { a } from "b"`;'),
          isFalse);
    });

    test('a template literal with expressions and nesting is not a module', () {
      const nested = 'var s = `a \${ `b \${ 1 + 2 }` } c`;\n'
          '// import "x"\nvar y = 1;';
      expect(ScriptSanitizer.hasImports(nested), isFalse);
    });

    test('an export inside a template literal is not an export', () {
      expect(
          ScriptSanitizer.hasExports('var t = `export \${n} rows`;'), isFalse);
    });
  });

  group('regex literals', () {
    test('a regex containing import is not a module', () {
      expect(ScriptSanitizer.hasImports(r'var re = /import .* from "x"/;'),
          isFalse);
    });

    test('a regex containing export is not an export', () {
      expect(ScriptSanitizer.hasExports(r'var re = /^export /;'), isFalse);
    });

    test('division after an expression stays a division', () {
      const code = 'var a = total / count;\n// import "./x.js"\nvar b = 2;';
      expect(ScriptSanitizer.hasImports(code), isFalse);
      expect(normalizeInline(code), contains('total / count'));
    });
  });

  group('property names and object keys', () {
    test('an object key named export is not an export', () {
      expect(ScriptSanitizer.hasExports('var o = { export: 1 };'), isFalse);
    });

    test('a property named export is not an export', () {
      expect(ScriptSanitizer.hasExports('a.export(1);'), isFalse);
    });

    test('an object key named import is not an import', () {
      expect(ScriptSanitizer.hasImports('var o = { import: 1 };'), isFalse);
    });

    test('a property named import is not an import', () {
      expect(ScriptSanitizer.hasImports('loader.import("x");'), isFalse);
    });
  });

  group('genuine ES modules still convert', () {
    test('named import', () {
      expect(
          ScriptSanitizer.hasImports('import { toast } from "./applix-ui.js";'),
          isTrue);
    });

    test('default import', () {
      expect(ScriptSanitizer.hasImports('import x from "./x.js";'), isTrue);
    });

    test('side-effect import', () {
      expect(ScriptSanitizer.hasImports('import "./setup.js";'), isTrue);
    });

    test('namespace import', () {
      expect(
          ScriptSanitizer.hasImports('import * as ns from "./ns.js";'), isTrue);
    });

    test('an inline import becomes a module tag', () {
      final out = normalizeInline('import { a } from "./a.js";');
      expect(out, contains('<script type="module">'));
    });

    test('dynamic import() is legal in a classic script', () {
      expect(
          ScriptSanitizer.hasImports('import("./lazy.js").then(f);'), isFalse);
    });

    test('import.meta is legal in a classic script', () {
      expect(
          ScriptSanitizer.hasImports('console.log(import.meta.url);'), isFalse);
    });
  });

  group('genuine exports are still stripped', () {
    test('export function', () {
      final out = ScriptSanitizer.stripExports(
          'export function addItem() { return 1; }');
      expect(out, contains('function addItem()'));
      expect(ScriptSanitizer.hasExports(out), isFalse);
    });

    test('export list', () {
      final out = ScriptSanitizer.stripExports(
          'function a() {}\nfunction b() {}\nexport { a, b };');
      expect(out, contains('function a() {}'));
      expect(out, isNot(contains('export')));
    });

    test('export star', () {
      final out = ScriptSanitizer.stripExports('export * from "./x.js";');
      expect(out, isNot(contains('export')));
    });

    test('export default function', () {
      expect(
          ScriptSanitizer.stripExports('export default function m() {}').trim(),
          'function m() {}');
    });

    test('export default expression', () {
      expect(ScriptSanitizer.stripExports('export default { title: "N" };'),
          contains('var defaultExport = { title: "N" };'));
    });
  });

  group('mixed JavaScript', () {
    test('a comment import plus a real export stays classic and is cleaned',
        () {
      const mixed = '// import helpers from "./helpers.js" (old pattern)\n'
          'export function greet() { return "hi"; }\n';
      expect(staysClassic(mixed), isTrue);
      final stripped = ScriptSanitizer.stripExports(mixed);
      expect(stripped, contains('function greet()'));
      expect(ScriptSanitizer.hasExports(stripped), isFalse);
      expect(stripped, contains('// import helpers from "./helpers.js"'));
    });

    test('a multi-file project with a comment import keeps the classic tag',
        () {
      const html = '<!DOCTYPE html><html><head></head><body>'
          '<button onclick="addItem()">Add</button>'
          '<script src="js/app.js"></script></body></html>';
      const appJs = '// you can import sample data from "seed.json"\n'
          'var items = [];\n'
          'function addItem() { items.push("Item"); }\n';
      final result =
          ScriptSanitizer.normalize(html, const {'js/app.js': appJs});
      expect(result.html, contains('<script src="js/app.js"></script>'));
      expect(result.html, isNot(contains('type="module"')));
      expect(result.files['js/app.js'], contains('function addItem()'));
      expect(result.files['js/app.js'], contains('import sample data'));
    });

    test('normalizing twice changes nothing', () {
      final once = normalizeInline('// import "seed.json"\nvar a = 1;');
      expect(ScriptSanitizer.normalize(once, const {}).html, once);
    });
  });

  group('JsLexer', () {
    test('comments are not tokens', () {
      final tokens = JsLexer.tokenize('// import x\nvar a = 1; /* export */');
      expect(tokens.map((t) => t.text), isNot(contains('import')));
      expect(tokens.map((t) => t.text), isNot(contains('export')));
    });

    test('a string literal is a single token', () {
      final tokens = JsLexer.tokenize('var a = "import b";');
      final strings = tokens.where((t) => t.type == JsTokenType.string);
      expect(strings.length, 1);
      expect(strings.first.text, '"import b"');
    });

    test('a regex literal is a single token', () {
      final tokens = JsLexer.tokenize(r'var re = /a\/b/g;');
      expect(tokens.where((t) => t.type == JsTokenType.regex).length, 1);
    });

    test('identifiers containing import are one token', () {
      final tokens = JsLexer.tokenize('importRecords(); var importCount = 1;');
      expect(tokens.map((t) => t.text), isNot(contains('import')));
    });
  });
}
