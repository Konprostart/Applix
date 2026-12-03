// Checks for the "Fix with AI" payload and the repair validator.
//
//   dart run tool/dart_checks/project_repair_check.dart
//
// The reported defect: the repair button sent only `widget.htmlContent`. For a
// multi-file app the broken JavaScript is in `js/app.js`, so the model was asked
// to fix a file it had never seen. It answered something plausible about
// index.html, the error stayed, and the app could not be repaired.
//
// Pure Dart, no Flutter.

import '../../lib/services/project_repair.dart';

int _passed = 0;
final List<String> _failures = [];

void check(String name, bool ok, [String detail = '']) {
  if (ok) {
    _passed++;
    return;
  }
  _failures.add('$name${detail.isEmpty ? '' : ' [$detail]'}');
}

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

void main() {
  // ── the payload contains the whole project ──────────────────────────────
  final message = ProjectRepair.buildMessage(
    entryName: 'index.html',
    files: {'index.html': _brokenHtml, 'js/app.js': _brokenAppJs},
    error: 'Uncaught ReferenceError: undefinedHelper is not defined '
        '@12:3 (js/app.js)',
    request: 'Build an inventory manager with a low-stock filter.',
  );

  check('payload includes the entry document', message.contains(_brokenHtml));
  check('payload includes js/app.js source',
      message.contains('function addItem()'), 'the file the error is in');
  check('payload names the file', message.contains('=== FILE: js/app.js ==='));
  check(
      'payload names the entry', message.contains('=== FILE: index.html ==='));
  check('payload carries the exact error',
      message.contains('ReferenceError: undefinedHelper is not defined'));
  check('payload identifies the error location',
      message.contains('ERROR LOCATION: js/app.js:12:3'), message);
  check('payload preserves the user request',
      message.contains('low-stock filter'));
  check('payload forbids module syntax',
      message.contains('Do not introduce ES module syntax'));
  check('payload forbids redesign', message.contains('Do not redesign'));

  // The platform kit is not the app's source; sending it wastes the budget and
  // invites the model to "fix" code it must not rewrite.
  final withKit = ProjectRepair.buildMessage(
    entryName: 'index.html',
    files: {
      'index.html': _brokenHtml,
      'js/app.js': _brokenAppJs,
      'applix-ui.js': 'window.AppliX = {};',
    },
    error: 'x',
  );
  check('platform kit is not sent as app source',
      !withKit.contains('=== FILE: applix-ui.js ==='));

  // ── error location parsing ──────────────────────────────────────────────
  const files = ['index.html', 'js/app.js', 'css/style.css'];

  final chromium = ProjectRepair.locate(
      'Uncaught ReferenceError: closeAllSheets is not defined @2684:85 '
      '(index.html)',
      files);
  check(
      'chromium style file', chromium.file == 'index.html', '${chromium.file}');
  check('chromium style line', chromium.line == 2684, '${chromium.line}');

  final colon = ProjectRepair.locate(
      'Uncaught SyntaxError: Unexpected token in js/app.js:12:4', files);
  check('colon style file', colon.file == 'js/app.js', '${colon.file}');
  check('colon style line', colon.line == 12, '${colon.line}');
  check('colon style column', colon.column == 4, '${colon.column}');

  final bare = ProjectRepair.locate('SyntaxError in css/style.css', files);
  check('bare file name', bare.file == 'css/style.css', '${bare.file}');

  final unknown = ProjectRepair.locate('Script error', files);
  check('unknown error has no file', unknown.file == null);

  final absolute = ProjectRepair.locate(
      'Error at https://appassets.androidplatform.net/assets/app/js/app.js:3:1',
      files);
  check('asset URL maps to a project file', absolute.file == 'js/app.js',
      '${absolute.file}');

  // ── validator: refuses a repair that does not fix the error ─────────────
  final unchanged = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: _brokenHtml,
    repairedFiles: const {'js/app.js': _brokenAppJs},
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('unchanged repair is rejected', !unchanged.ok);
  check('unchanged repair explains why',
      unchanged.summary.contains('unchanged'), unchanged.summary);

  final empty = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: '   ',
    repairedFiles: const {},
    error: 'ReferenceError: x is not defined',
    entryName: 'index.html',
  );
  check('empty repair is rejected', !empty.ok);

  // ── validator: accepts a real fix ───────────────────────────────────────
  const fixedAppJs = '''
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
  final good = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: _brokenHtml,
    repairedFiles: const {'js/app.js': fixedAppJs},
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('a real fix passes', good.ok, good.problems.join('; '));

  // ── validator: the repair defined the missing name but dropped a file ───
  final droppedFile = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {
      'js/app.js': _brokenAppJs,
      'css/style.css': 'body{margin:0}',
    },
    repairedHtml: _brokenHtml,
    repairedFiles: const {'js/app.js': fixedAppJs},
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('dropping a file is rejected', !droppedFile.ok);
  check(
      'dropped file is named',
      droppedFile.problems.any((p) => p.contains('css/style.css')),
      droppedFile.problems.join('; '));

  // ── validator: a removed element the app looks up ───────────────────────
  final droppedElement = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: '<html><body><h1>Stock</h1><button onclick="addItem()">Add'
        '</button><script src="js/app.js"></script></body></html>',
    repairedFiles: const {'js/app.js': fixedAppJs},
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('removing a referenced element is rejected', !droppedElement.ok);
  check(
      'the missing id is named',
      droppedElement.problems.any((p) => p.contains('#list')),
      droppedElement.problems.join('; '));

  // ── validator: persistence must survive ─────────────────────────────────
  const persisting = '''
var notes = JSON.parse(localStorage.getItem('notes') || '[]');
function save() { localStorage.setItem('notes', JSON.stringify(notes)); }
''';
  final lostStorage = RepairValidator.validate(
    originalHtml: '<html><body><ul id="notes"></ul>'
        '<script src="app.js"></script></body></html>',
    originalFiles: const {'app.js': persisting},
    repairedHtml: '<html><body><ul id="notes"></ul>'
        '<script src="app.js"></script></body></html>',
    repairedFiles: const {
      'app.js': 'var notes = [];\nfunction save() { notes.push(1); }\n',
    },
    error: 'Uncaught TypeError: x',
    entryName: 'index.html',
  );
  check('losing persistence is rejected', !lostStorage.ok);
  check(
      'persistence loss is explained',
      lostStorage.problems.any((p) => p.contains('persistence')),
      lostStorage.problems.join('; '));

  // ── validator: the reported function must actually be defined ───────────
  final stillUndefined = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: _brokenHtml,
    repairedFiles: const {
      'js/app.js': 'var items = [];\nfunction addItem() { items.push(1); '
          'undefinedHelper(); }\n',
    },
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('a fix that leaves the name undefined is rejected', !stillUndefined.ok);
  check(
      'the undefined name is named',
      stillUndefined.problems.any((p) => p.contains('undefinedHelper')),
      stillUndefined.problems.join('; '));

  // `window.x = function` also counts as defining it.
  final windowDefined = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: _brokenHtml,
    repairedFiles: const {
      'js/app.js': 'var items = [];\n'
          'window.undefinedHelper = function () { return 1; };\n'
          'function addItem() { undefinedHelper(); }\n',
    },
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('window assignment counts as defined', windowDefined.ok,
      windowDefined.problems.join('; '));

  // ── validator: a repair must not turn the app into a module ─────────────
  final moduleRepair = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: _brokenHtml.replaceFirst('<script src="js/app.js"></script>',
        '<script type="module" src="js/app.js"></script>'),
    repairedFiles: const {'js/app.js': fixedAppJs},
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('adding module syntax is rejected', !moduleRepair.ok);
  check(
      'module syntax is named',
      moduleRepair.problems.any((p) => p.contains('module')),
      moduleRepair.problems.join('; '));

  // ── validator: a much smaller rewrite is rejected ───────────────────────
  final bigOriginal = '<html><body><ul id="list"></ul>${'x' * 6000}'
      '<script src="app.js"></script></body></html>';
  final tinyRepair = RepairValidator.validate(
    originalHtml: bigOriginal,
    originalFiles: const {'js/app.js': _brokenAppJs},
    repairedHtml: '<html><body><ul id="list"></ul>'
        '<script src="app.js"></script></body></html>',
    repairedFiles: const {'js/app.js': fixedAppJs},
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('a wholesale rewrite is rejected', !tinyRepair.ok);
  check(
      'the size loss is explained',
      tinyRepair.problems.any((p) => p.contains('smaller')),
      tinyRepair.problems.join('; '));

  // ── single-file project: a single-file repair is fine ───────────────────
  const single = '<html><body><ul id="list"></ul>'
      '<script>function addItem(){ undefinedHelper(); }</script></body></html>';
  final singleFix = RepairValidator.validate(
    originalHtml: single,
    originalFiles: const {},
    repairedHtml: single.replaceFirst('undefinedHelper();',
        'document.getElementById("list").textContent = "ok";'),
    repairedFiles: const {},
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('single-file repair with the bad call removed passes', singleFix.ok,
      singleFix.problems.join('; '));

  // ── a multi-file repair that keeps every file passes ────────────────────
  final keepsAll = RepairValidator.validate(
    originalHtml: _brokenHtml,
    originalFiles: const {
      'js/app.js': _brokenAppJs,
      'css/style.css': 'body{margin:0}',
    },
    repairedHtml: _brokenHtml,
    repairedFiles: const {
      'js/app.js': fixedAppJs,
      'css/style.css': 'body{margin:0}',
    },
    error: 'ReferenceError: undefinedHelper is not defined',
    entryName: 'index.html',
  );
  check('a multi-file repair keeping every file passes', keepsAll.ok,
      keepsAll.problems.join('; '));

  if (_failures.isEmpty) {
    print('project_repair_check: $_passed passed, 0 failed');
    return;
  }
  print('project_repair_check: $_passed passed, ${_failures.length} FAILED');
  for (final failure in _failures) {
    print('  FAIL $failure');
  }
  throw StateError('${_failures.length} assertion(s) failed');
}
