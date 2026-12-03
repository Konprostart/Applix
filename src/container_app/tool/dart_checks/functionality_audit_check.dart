/// Local mirror of `test/functionality_audit_test.dart` for environments
/// without Flutter.
///
/// `flutter test` is the CI gate; this file exists so the same expectations can
/// be exercised with a plain Dart SDK:
///
///   dart run tool/dart_checks/functionality_audit_check.dart
library;

import '../../lib/services/functionality_audit.dart';

const staticMockup = '''
<!DOCTYPE html>
<html lang="en" data-applix-theme="dark">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Stockroom</title>
<script src="applix-ui.js"></script>
</head>
<body>
  <div class="ax-page">
    <div class="ax-card"><b class="ax-num">148</b> items</div>
    <div class="ax-segmented"><button>All</button><button>Low</button></div>
    <input class="ax-input" type="search" placeholder="Search">
    <div class="ax-list"><div class="ax-row">Blue widget</div></div>
    <button class="ax-btn ax-btn--primary">Add item</button>
  </div>
</body>
</html>
''';

const imageInterface = '''
<!DOCTYPE html>
<html lang="en"><head><meta name="viewport" content="width=device-width"></head>
<body>
  <img src="data:image/png;base64,iVBORw0KGgo=" alt="Stockroom dashboard">
</body></html>
''';

const platformScriptsOnly = '''
<!DOCTYPE html>
<html lang="en"><head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="theme-color" content="#0B0B12">
<script id="applix-runtime">
  window.addEventListener('error', function () {});
  document.addEventListener('click', function () {});
</script>
</head><body>
  <button class="ax-btn">Add item</button>
  <button class="ax-btn">Delete</button>
</body></html>
''';

const workingApp = r'''
<!DOCTYPE html>
<html lang="en"><head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<script src="applix-ui.js"></script>
</head><body>
  <div class="ax-page">
    <ul class="ax-list" id="list"></ul>
    <button class="ax-btn" id="add">Add</button>
  </div>
<script>
(function () {
  var items = JSON.parse((window.iappyx && iappyx.load('items')) || '[]');
  var list = document.getElementById('list');
  function render() {
    list.textContent = '';
    items.forEach(function (item) {
      var li = document.createElement('li');
      li.className = 'ax-row';
      li.textContent = item;
      list.appendChild(li);
    });
  }
  document.getElementById('add').addEventListener('click', function () {
    items.push('Item ' + (items.length + 1));
    if (window.iappyx) iappyx.save('items', JSON.stringify(items));
    render();
  });
  render();
})();
</script>
</body></html>
''';

var failures = 0;

void expect(bool ok, String what) {
  if (ok) {
    print('  ok   $what');
  } else {
    failures++;
    print('  FAIL $what');
  }
}

void main() {
  print('FunctionalityAudit');

  final mockupCodes =
      FunctionalityAudit.audit(staticMockup).map((i) => i.code).toSet();
  expect(mockupCodes.contains('no-behavior'), 'static mockup: no-behavior');
  expect(mockupCodes.contains('dead-controls'), 'static mockup: dead-controls');
  expect(!FunctionalityAudit.canBuild(staticMockup), 'static mockup is blocked');

  final imageCodes =
      FunctionalityAudit.audit(imageInterface).map((i) => i.code).toSet();
  expect(imageCodes.contains('image-interface'), 'image interface: image-interface');
  expect(!FunctionalityAudit.canBuild(imageInterface), 'image interface is blocked');

  expect(!FunctionalityAudit.canBuild(platformScriptsOnly),
      'platform guard script cannot make a static page look alive');

  final missingCodes = FunctionalityAudit.audit(
    '<html><body><button class="ax-btn">Go</button>'
    '<script src="src/app.js"></script></body></html>',
    files: const {},
  ).map((i) => i.code).toSet();
  expect(missingCodes.contains('missing-script'), 'missing project script is reported');

  const inlineHandler = '<html><body><button class="ax-btn" '
      'onclick="this.disabled=true">Go</button></body></html>';
  final inlineCodes =
      FunctionalityAudit.audit(inlineHandler).map((i) => i.code).toSet();
  expect(!inlineCodes.contains('dead-controls'), 'inline handler counts as behaviour');
  expect(!inlineCodes.contains('no-behavior'), 'inline handler counts as a script');

  const noopHandlers = '''<html><body>
  <button class="ax-btn" id="a">Add</button>
  <button class="ax-btn" id="b">Delete</button>
  <script>
    document.getElementById('a').addEventListener('click', function () { });
    document.getElementById('b').onclick = () => {};
  </script>
</body></html>''';
  final noopCodes =
      FunctionalityAudit.audit(noopHandlers).map((i) => i.code).toSet();
  expect(noopCodes.contains('empty-handlers'),
      'empty handlers are not behaviour');
  expect(!FunctionalityAudit.canBuild(noopHandlers),
      'a mockup with fake handlers is blocked');

  const noopInline = '<html><body>'
      '<button class="ax-btn" onclick="return false">Add</button>'
      '<button class="ax-btn" onclick="">Delete</button></body></html>';
  expect(FunctionalityAudit.audit(noopInline).map((i) => i.code).contains('empty-handlers'),
      'inline no-op handlers are reported');

  expect(FunctionalityAudit.audit(workingApp).isEmpty, 'working app passes');
  expect(FunctionalityAudit.canBuild(workingApp), 'working app can build');

  const multiFile = '<html><body><ul class="ax-list" id="list"></ul>'
      '<button class="ax-btn" id="add">Add</button>'
      '<script src="src/app.js"></script></body></html>';
  final multiFileFiles = {
    'src/app.js': "document.getElementById('add')"
        ".addEventListener('click', function () {"
        " document.getElementById('list').innerHTML += '<li>new</li>'; });",
  };
  expect(FunctionalityAudit.canBuild(multiFile, files: multiFileFiles),
      'handler in a project file counts');

  const readOnly = r'''
<html><body>
  <ul class="ax-list" id="list"></ul>
  <button class="ax-btn" id="load">Load contacts</button>
  <script>
    document.getElementById('load').addEventListener('click', function () {
      window.iappyx.contacts.getAll(function (r) {
        document.getElementById('list').textContent = r.contacts.length;
      });
    });
  </script>
</body></html>''';
  expect(FunctionalityAudit.canBuild(readOnly),
      'read-only device viewer is not forced to persist');

  const noPersistence = r'''
<html><body>
  <ul class="ax-list" id="list"></ul>
  <button class="ax-btn" id="add">Add entry</button>
  <script>
    var rows = [];
    document.getElementById('add').addEventListener('click', function () {
      rows.push('x');
      document.getElementById('list').innerHTML = '<li>' + rows.length + '</li>';
    });
  </script>
</body></html>''';
  final advisory = FunctionalityAudit.audit(noPersistence);
  expect(advisory.map((i) => i.code).contains('no-persistence'),
      'record app without save is reported');
  expect(advisory.where((i) => i.blocking).isEmpty,
      'no-persistence is advisory, never a hard block');
  expect(FunctionalityAudit.canBuild(noPersistence),
      'advisory finding does not block the build');

  final message = FunctionalityAudit.buildRepairMessage(
    FunctionalityAudit.blockingIssues(staticMockup),
  );
  expect(message.contains('static mockup'), 'repair prompt names the failure');
  expect(message.contains('iappyx.save'), 'repair prompt asks for persistence');
  expect(message.contains('Never use an image as the interface'),
      'repair prompt forbids image interfaces');

  if (failures > 0) {
    print('$failures failure(s)');
    throw StateError('$failures functionality-audit expectation(s) failed');
  }
  print('FunctionalityAudit checks passed.');
}
