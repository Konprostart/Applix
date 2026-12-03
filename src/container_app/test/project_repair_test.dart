// "Fix with AI" regression tests.
//
// Two confirmed defects are pinned here:
//
//  1. the repair request carried only the entry document, so for a multi-file
//     project the model never saw `js/app.js` - the file the error was in;
//  2. whatever came back was applied without validation, so an incomplete or
//     unrelated answer could replace a working app.
//
// `ProjectRepair.buildMessage` and `RepairValidator` are pure Dart, so these
// assertions run the same code the preview screen runs.

import 'package:applix/services/project_repair.dart';
import 'package:flutter_test/flutter_test.dart';

const _brokenAppJs = '''
var items = [];
function addItem() {
  items.push("Item");
  undefinedHelper();
}
function render() {
  document.getElementById('list').innerHTML = items.join('');
}
''';

const _brokenHtml = '''<!DOCTYPE html>
<html><head></head><body>
<h1>Stock</h1>
<ul id="list"></ul>
<input id="name">
<button onclick="addItem()">Add</button>
<script src="js/app.js"></script>
</body></html>''';

const _fixedAppJs = '''
var items = [];
function undefinedHelper() { return 1; }
function addItem() {
  items.push("Item");
  undefinedHelper();
  render();
}
function render() {
  document.getElementById('list').innerHTML = items.join('');
}
''';

RepairValidation _validate({
  String originalHtml = _brokenHtml,
  Map<String, String> originalFiles = const {'js/app.js': _brokenAppJs},
  String repairedHtml = _brokenHtml,
  Map<String, String> repairedFiles = const {'js/app.js': _fixedAppJs},
  String error = 'ReferenceError: undefinedHelper is not defined',
}) =>
    RepairValidator.validate(
      originalHtml: originalHtml,
      originalFiles: originalFiles,
      repairedHtml: repairedHtml,
      repairedFiles: repairedFiles,
      error: error,
      entryName: 'index.html',
    );

void main() {
  group('the repair request contains the complete project', () {
    final message = ProjectRepair.buildMessage(
      entryName: 'index.html',
      files: {'index.html': _brokenHtml, 'js/app.js': _brokenAppJs},
      error: 'Uncaught ReferenceError: undefinedHelper is not defined '
          '@12:3 (js/app.js)',
      request: 'Build an inventory manager with a low-stock filter.',
    );

    test('the entry document is included', () {
      expect(message, contains('<ul id="list"></ul>'));
    });

    test('the JavaScript file is included with its filename', () {
      expect(message, contains('=== FILE: js/app.js ==='));
      expect(message, contains('function addItem()'));
    });

    test('the file containing the error is named', () {
      expect(message, contains('ERROR LOCATION: js/app.js:12:3'));
    });

    test('the exact error is included verbatim', () {
      expect(message, contains('undefinedHelper is not defined'));
    });

    test('the original user request is preserved', () {
      expect(message, contains('low-stock filter'));
    });

    test('redesign and module syntax are forbidden', () {
      expect(message, contains('Do not redesign'));
      expect(message, contains('Do not introduce ES module syntax'));
    });

    test('the platform kit is not offered as app source', () {
      final withKit = ProjectRepair.buildMessage(
        entryName: 'index.html',
        files: {
          'index.html': _brokenHtml,
          'js/app.js': _brokenAppJs,
          'applix-ui.js': 'window.AppliX = {};',
        },
        error: 'x',
      );
      expect(withKit, isNot(contains('=== FILE: applix-ui.js ===')));
    });
  });

  group('error location parsing', () {
    const files = ['index.html', 'js/app.js', 'css/style.css'];

    test('chromium "line:col (url)" form', () {
      final at = ProjectRepair.locate(
          'Uncaught ReferenceError: x is not defined @2684:85 (index.html)',
          files);
      expect(at.file, 'index.html');
      expect(at.line, 2684);
      expect(at.column, 85);
    });

    test('"file:line:col" form', () {
      final at = ProjectRepair.locate('SyntaxError in js/app.js:12:4', files);
      expect(at.file, 'js/app.js');
      expect(at.line, 12);
      expect(at.column, 4);
    });

    test('asset URL maps back to the project path', () {
      final at = ProjectRepair.locate(
          'Error at https://appassets.androidplatform.net/assets/app/js/app.js:3:1',
          files);
      expect(at.file, 'js/app.js');
    });

    test('a bare file name is found', () {
      expect(ProjectRepair.locate('SyntaxError in css/style.css', files).file,
          'css/style.css');
    });

    test('an unnamed error falls back to the entry document', () {
      expect(ProjectRepair.locate('Script error', files).file, isNull);
    });
  });

  group('the validator rejects repairs that are not repairs', () {
    test('an unchanged answer', () {
      final result =
          _validate(repairedFiles: const {'js/app.js': _brokenAppJs});
      expect(result.ok, isFalse);
      expect(result.summary, contains('unchanged'));
    });

    test('an empty answer', () {
      final result = _validate(repairedHtml: '  ', repairedFiles: const {});
      expect(result.ok, isFalse);
    });

    test('a repair that drops a project file', () {
      final result = _validate(
        originalFiles: const {
          'js/app.js': _brokenAppJs,
          'css/style.css': 'body{margin:0}',
        },
      );
      expect(result.ok, isFalse);
      expect(result.problems.join(' '), contains('css/style.css'));
    });

    test('a repair that removes an element the app looks up', () {
      final result = _validate(
        repairedHtml: '<html><body><h1>Stock</h1>'
            '<button onclick="addItem()">Add</button>'
            '<script src="js/app.js"></script></body></html>',
      );
      expect(result.ok, isFalse);
      expect(result.problems.join(' '), contains('#list'));
    });

    test('a repair that loses persistence', () {
      final result = RepairValidator.validate(
        originalHtml: '<html><body><ul id="notes"></ul>'
            '<script src="app.js"></script></body></html>',
        originalFiles: const {
          'app.js': "var n = JSON.parse(localStorage.getItem('n') || '[]');\n"
              "function save() { localStorage.setItem('n', '[]'); }",
        },
        repairedHtml: '<html><body><ul id="notes"></ul>'
            '<script src="app.js"></script></body></html>',
        repairedFiles: const {'app.js': 'var n = [];\nfunction save() {}\n'},
        error: 'Uncaught TypeError: x',
        entryName: 'index.html',
      );
      expect(result.ok, isFalse);
      expect(result.problems.join(' '), contains('persistence'));
    });

    test('a repair that leaves the reported name undefined', () {
      final result = _validate(
        repairedFiles: const {
          'js/app.js': 'function addItem() { undefinedHelper(); }\n',
        },
      );
      expect(result.ok, isFalse);
      expect(result.problems.join(' '), contains('undefinedHelper'));
    });

    test('a repair that adds ES module syntax', () {
      final result = _validate(
        repairedHtml: _brokenHtml.replaceFirst(
            '<script src="js/app.js"></script>',
            '<script type="module" src="js/app.js"></script>'),
      );
      expect(result.ok, isFalse);
      expect(result.problems.join(' '), contains('module'));
    });

    test('a wholesale rewrite that returns a fraction of the app', () {
      final big = '<html><body><ul id="list"></ul>${'x' * 6000}'
          '<script src="js/app.js"></script></body></html>';
      final result = _validate(originalHtml: big);
      expect(result.ok, isFalse);
      expect(result.problems.join(' '), contains('smaller'));
    });
  });

  group('the validator accepts a real repair', () {
    test('defining the missing function', () {
      expect(_validate().ok, isTrue, reason: _validate().problems.join('; '));
    });

    test('removing the bad call instead of defining it', () {
      final result = _validate(
        originalHtml: '<html><body><ul id="list"></ul><script>'
            'function addItem(){ undefinedHelper(); }</script></body></html>',
        originalFiles: const {},
        repairedHtml: '<html><body><ul id="list"></ul><script>'
            'function addItem(){ document.getElementById("list").textContent="ok"; }'
            '</script></body></html>',
        repairedFiles: const {},
      );
      expect(result.ok, isTrue, reason: result.problems.join('; '));
    });

    test('attaching it to window', () {
      final result = _validate(
        repairedFiles: const {
          'js/app.js': 'window.undefinedHelper = function () { return 1; };\n'
              'function addItem() { undefinedHelper(); }\n',
        },
      );
      expect(result.ok, isTrue, reason: result.problems.join('; '));
    });

    test('a multi-file repair that keeps every file', () {
      final result = _validate(
        originalFiles: const {
          'js/app.js': _brokenAppJs,
          'css/style.css': 'body{margin:0}',
        },
        repairedFiles: const {
          'js/app.js': _fixedAppJs,
          'css/style.css': 'body{margin:0}',
        },
      );
      expect(result.ok, isTrue, reason: result.problems.join('; '));
    });
  });
}
