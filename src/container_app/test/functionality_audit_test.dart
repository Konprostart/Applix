// The gate that stops a generated mockup from becoming an APK.
//
// 0.9.19 shipped an app that "looked like a picture": a complete, polished
// layout with no JavaScript, five controls and one click handler nowhere. Every
// check in the pipeline passed it because every check asked whether the app
// *rendered*. These tests pin the questions that were missing, and they pin the
// absence of false positives on the apps Applix itself ships.
import 'package:flutter_test/flutter_test.dart';
import 'package:applix/services/functionality_audit.dart';

/// A stock dashboard: rich markup, real kit classes, zero behaviour.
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

/// A screenshot used as the product.
const imageInterface = '''
<!DOCTYPE html>
<html lang="en"><head><meta name="viewport" content="width=device-width"></head>
<body>
  <img src="data:image/png;base64,iVBORw0KGgo=" alt="Stockroom dashboard">
</body></html>
''';

/// Real behaviour: a list, an add form, persistence.
const workingApp = '''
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

/// Scripts the platform injects. They contain `addEventListener` calls, so an
/// audit that counted them would call every static page interactive.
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

void main() {
  group('FunctionalityAudit rejects a mockup', () {
    test('markup with no application script is no-behavior + dead-controls', () {
      final codes = FunctionalityAudit.audit(staticMockup)
          .map((i) => i.code)
          .toSet();
      expect(codes, contains('no-behavior'));
      expect(codes, contains('dead-controls'));
      expect(FunctionalityAudit.canBuild(staticMockup), isFalse);
    });

    test('an image used as the interface is image-interface', () {
      final codes = FunctionalityAudit.audit(imageInterface)
          .map((i) => i.code)
          .toSet();
      expect(codes, contains('image-interface'));
      expect(FunctionalityAudit.canBuild(imageInterface), isFalse);
    });

    test('the platform runtime guard cannot make a static page look alive', () {
      // The guard is a script with listeners; it must be excluded, or every
      // prepared app (guard + kit injected) would pass the audit.
      expect(FunctionalityAudit.canBuild(platformScriptsOnly), isFalse);
    });

    test('a script that loads a project file the app does not ship is reported',
        () {
      final codes = FunctionalityAudit.audit(
        '<html><body><button class="ax-btn">Go</button>'
        '<script src="src/app.js"></script></body></html>',
        files: const {},
      ).map((i) => i.code).toSet();
      expect(codes, contains('missing-script'));
    });

    test('fake handlers are not behaviour', () {
      // The shape a mockup uses to look interactive: a listener on every button
      // with an empty body. A regex over the source cannot tell it from a real
      // handler; this rule can.
      const noop = '<html><body>'
          '<button class="ax-btn" id="a">Add</button>'
          '<button class="ax-btn" id="b">Delete</button>'
          "<script>document.getElementById('a')"
          ".addEventListener('click', function () { });"
          "document.getElementById('b').onclick = () => {};</script>"
          '</body></html>';
      final codes = FunctionalityAudit.audit(noop).map((i) => i.code).toSet();
      expect(codes, contains('empty-handlers'));
      expect(FunctionalityAudit.canBuild(noop), isFalse);
    });

    test('an inline handler alone still counts as behaviour', () {
      const doc = '<html><body><button class="ax-btn" '
          'onclick="this.disabled=true">Go</button></body></html>';
      final codes =
          FunctionalityAudit.audit(doc).map((i) => i.code).toSet();
      expect(codes, isNot(contains('dead-controls')));
      expect(codes, isNot(contains('no-behavior')));
    });
  });

  group('FunctionalityAudit accepts real apps', () {
    test('a working list app passes', () {
      expect(FunctionalityAudit.audit(workingApp), isEmpty);
      expect(FunctionalityAudit.canBuild(workingApp), isTrue);
    });

    test('a bound handler in a project file counts', () {
      final doc = '<html><body><ul class="ax-list" id="list"></ul>'
          '<button class="ax-btn" id="add">Add</button>'
          '<script src="src/app.js"></script></body></html>';
      final files = {
        'src/app.js': "document.getElementById('add')"
            ".addEventListener('click', function () {"
            " document.getElementById('list').innerHTML += '<li>new</li>'; });",
      };
      expect(FunctionalityAudit.canBuild(doc, files: files), isTrue);
    });

    test('a read-only viewer is not forced to persist', () {
      // Device data (contacts, a log) lives outside the WebView; flagging it
      // would block a legitimate app.
      const doc = r'''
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
      expect(FunctionalityAudit.canBuild(doc), isTrue);
    });
  });

  group('advisory rules', () {
    test('a record app that saves nothing is reported but not blocked', () {
      // A record app that stores data on the device calendar, in SQLite or on a
      // server has nothing to `iappyx.save`; the finding is a repair hint only.
      const doc = r'''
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
      final issues = FunctionalityAudit.audit(doc);
      expect(issues.map((i) => i.code), contains('no-persistence'));
      expect(issues.where((i) => i.blocking), isEmpty);
      expect(FunctionalityAudit.canBuild(doc), isTrue);
    });
  });

  group('repair prompt', () {
    test('names the failure and asks for behaviour, not a redesign', () {
      final message = FunctionalityAudit.buildRepairMessage(
        FunctionalityAudit.blockingIssues(staticMockup),
      );
      expect(message, contains('static mockup'));
      expect(message, contains('iappyx.save'));
      expect(message, contains('Never use an image as the interface'));
    });
  });
}
