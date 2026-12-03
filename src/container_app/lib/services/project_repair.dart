/// "Fix with AI" as pure Dart: what the model is sent, and what may be applied.
///
/// Two defects made the repair button useless even when the model answered
/// well:
///
///   1. it was sent **only the entry document** (`widget.htmlContent`). For a
///      multi-file project the JavaScript lives in `js/app.js`; the model was
///      asked to fix a syntax error in a file it could not see, so it answered
///      something plausible about `index.html` and the error stayed.
///   2. whatever came back was applied without any check - an incomplete or
///      unrelated answer replaced a working app.
///
/// This file fixes both deterministically. [ProjectRepair.buildMessage] sends
/// the whole project with filenames and marks the file the error came from;
/// [RepairValidator] refuses a repair that drops files, drops referenced
/// elements, loses persistence or does not address the reported error.
///
/// No Flutter dependency, so `test/project_repair_test.dart` and
/// `tool/dart_checks/project_repair_check.dart` run it unchanged.
library;

/// One V8/WebView style error location: `... @2684:85 (index.html)`.
class RepairLocation {
  final String? file;
  final int? line;
  final int? column;

  const RepairLocation({this.file, this.line, this.column});

  @override
  String toString() =>
      'RepairLocation(${file ?? '-'}:${line ?? '-'}:${column ?? '-'})';
}

class ProjectRepair {
  /// Files the platform injects; a repair must never be asked to rewrite them.
  static bool isPlatformFile(String path) {
    final p = path.toLowerCase();
    return p == 'applix-ui.js' ||
        p == 'applix-ui.css' ||
        p.startsWith('applix-runtime') ||
        p == 'app.json';
  }

  /// Finds the file an error came from.
  ///
  /// WebView reports errors as `Uncaught ReferenceError: x is not defined
  /// @2684:85 (index.html)` (Chromium 88+) or `js/app.js:12:4`. When the error
  /// carries no name, the entry document is the best guess - a syntax error in
  /// a file that is inlined into the entry is genuinely reported against the
  /// entry.
  static RepairLocation locate(String error, Iterable<String> files) {
    final text = error.trim();
    if (text.isEmpty) return const RepairLocation();

    // `@2684:85 (index.html)` - Chromium's "line:col (sourceURL)" suffix.
    final withSource = RegExp(r'@(\d+):(\d+)\s*\(([^)]+)\)').firstMatch(text);
    if (withSource != null) {
      final raw = withSource.group(3)!.trim();
      return RepairLocation(
        file: _matchFile(raw, files),
        line: int.tryParse(withSource.group(1)!),
        column: int.tryParse(withSource.group(2)!),
      );
    }

    // `js/app.js:12:4`
    for (final m in RegExp(r'([\w./-]+\.(?:js|mjs|html|css)):(\d+):(\d+)')
        .allMatches(text)) {
      final file = _matchFile(m.group(1)!, files);
      if (file != null) {
        return RepairLocation(
          file: file,
          line: int.tryParse(m.group(2)!),
          column: int.tryParse(m.group(3)!),
        );
      }
    }

    // A bare file name anywhere in the message.
    for (final name in files) {
      if (isPlatformFile(name)) continue;
      final base = name.split('/').last;
      if (text.contains(name) || (base.contains('.') && text.contains(base))) {
        return RepairLocation(file: name);
      }
    }
    return const RepairLocation();
  }

  static String? _matchFile(String raw, Iterable<String> files) {
    var candidate = raw.trim();
    final lower = candidate.toLowerCase();
    if (lower.startsWith('http:') || lower.startsWith('https:')) {
      // `https://appassets.androidplatform.net/assets/app/index.html`
      final cut = candidate.indexOf('/assets/app/');
      if (cut != -1)
        candidate = candidate.substring(cut + '/assets/app/'.length);
    }
    if (candidate.startsWith('file://')) {
      final cut = candidate.lastIndexOf('/');
      if (cut != -1) candidate = candidate.substring(cut + 1);
    }
    while (candidate.startsWith('./')) {
      candidate = candidate.substring(2);
    }
    while (candidate.startsWith('/')) {
      candidate = candidate.substring(1);
    }
    for (final name in files) {
      if (name == candidate) return name;
    }
    final base = candidate.split('/').last;
    for (final name in files) {
      if (name.split('/').last == base) return name;
    }
    return null;
  }

  /// The user message for a repair.
  ///
  /// Contains, in this order: the exact error and the file it came from, the
  /// user's original request (so the repair cannot "simplify" the app into
  /// something else), and the complete source of every project file with its
  /// filename. Nothing is summarised: a repair pass that cannot see the code it
  /// is fixing is what made this feature useless.
  static String buildMessage({
    required String entryName,
    required Map<String, String> files,
    required String error,
    String request = '',
    String language = 'html',
  }) {
    final location = locate(error, [entryName, ...files.keys]);
    final culprit = location.file ?? entryName;
    final buffer = StringBuffer();

    buffer.writeln('The app below fails at runtime. Fix that error.');
    buffer.writeln();
    buffer.writeln('ERROR (verbatim from the WebView console):');
    buffer.writeln(error.trim());
    buffer.writeln();
    buffer.writeln('ERROR LOCATION: $culprit'
        '${location.line == null ? '' : ':${location.line}'}'
        '${location.column == null ? '' : ':${location.column}'}');
    buffer.writeln();

    if (request.trim().isNotEmpty) {
      buffer.writeln('THE USER ORIGINAL REQUEST (source of truth - keep every '
          'feature it asks for):');
      for (final line in request.trim().split('\n')) {
        buffer.writeln('  ${line.trimRight()}');
      }
      buffer.writeln();
    }

    buffer.writeln('RULES:');
    buffer.writeln('- Change only what is needed to fix the error. Do not '
        'redesign, rename, restructure or remove working features.');
    buffer.writeln('- Keep every project file below. Keep every element id, '
        'every stored key and every working handler.');
    buffer
        .writeln('- Do not introduce ES module syntax: no `import` / `export` '
            'statements, no `type="module"`.');
    buffer
        .writeln('- Return the complete corrected project, not a fragment and '
            'not a description.');
    buffer.writeln();

    buffer.writeln('COMPLETE PROJECT SOURCE:');
    buffer.writeln();
    buffer.writeln('=== FILE: $entryName ===');
    buffer.writeln(files[entryName] ?? '');
    buffer.writeln();
    for (final name in files.keys.toList()..sort()) {
      if (name == entryName || isPlatformFile(name)) continue;
      buffer.writeln('=== FILE: $name ===');
      buffer.writeln(files[name] ?? '');
      buffer.writeln();
    }

    buffer.writeln(
        'Reply with the whole ${language == 'json' ? 'project' : 'app'}: '
        'one complete JSON project block '
        '{"entry":"$entryName","files":{...}} when the project has more than '
        'one file, otherwise one complete HTML document. No commentary.');
    return buffer.toString();
  }
}

/// The outcome of checking a candidate repair before it is applied.
class RepairValidation {
  final List<String> problems;

  const RepairValidation(this.problems);

  bool get ok => problems.isEmpty;

  /// One sentence for the user, or an empty string when the repair is fine.
  String get summary {
    if (ok) return '';
    if (problems.length == 1) return problems.first;
    return '${problems.first} (and ${problems.length - 1} more)';
  }
}

class RepairValidator {
  /// Ids the code itself looks up; losing one is a guaranteed `TypeError`.
  static final RegExp _idLookup = RegExp(
    r'''(?:getElementById\s*\(\s*|querySelector\s*\(\s*['"]#)(['"]?)([\w-]+)\1''',
  );

  static final RegExp _elementId =
      RegExp(r'''\bid\s*=\s*["']([^"']+)["']''', caseSensitive: false);

  /// Checks a candidate repair against the project it was asked to fix.
  ///
  /// [originalHtml] / [originalFiles] are the project as it was, [repairedHtml]
  /// / [repairedFiles] as the model returned it. [error] is the console error the
  /// repair had to fix.
  static RepairValidation validate({
    required String originalHtml,
    required Map<String, String> originalFiles,
    required String repairedHtml,
    required Map<String, String> repairedFiles,
    required String error,
    required String entryName,
  }) {
    final problems = <String>[];
    final html = repairedHtml.trim();

    if (html.isEmpty) {
      return const RepairValidation(['The AI did not return an app.']);
    }
    if (html == originalHtml.trim() &&
        _sameFiles(originalFiles, repairedFiles)) {
      return const RepairValidation(
          ['The AI returned the code unchanged, so the error is not fixed.']);
    }

    // The whole project must still be there. A repair is not a rewrite.
    final repairedNames = repairedFiles.keys.toSet()..add(entryName);
    for (final name in originalFiles.keys) {
      if (ProjectRepair.isPlatformFile(name) || name == entryName) continue;
      if (!repairedNames.contains(name)) {
        problems.add('The repair dropped the file $name.');
        break;
      }
    }

    // Every element the app's own code looks up must still exist.
    final referenced = _idLookup
        .allMatches('$originalHtml\n${originalFiles.values.join('\n')}')
        .map((m) => m.group(2)!)
        .toSet();
    final present = _elementId
        .allMatches('$html\n${repairedFiles.values.join('\n')}')
        .map((m) => m.group(1)!)
        .toSet();
    final missingIds = referenced.difference(present);
    if (missingIds.isNotEmpty) {
      problems.add('The repair removed the element '
          '${missingIds.first.isEmpty ? '' : '#${missingIds.first}'} the app '
          'uses.');
    }

    // Losing storage silently loses the user's data.
    final allOriginal = '$originalHtml\n${originalFiles.values.join('\n')}';
    final allRepaired = '$html\n${repairedFiles.values.join('\n')}';
    if (_persists(allOriginal) && !_persists(allRepaired)) {
      problems.add('The repair removed the data persistence the app had.');
    }

    // A `ReferenceError: x is not defined` is fixed either by defining x or by
    // removing the call to it. What must not survive is a call to a name that
    // is still undefined - that is the same crash, unchanged.
    final undefined = _undefinedName(error);
    if (undefined != null &&
        _calls(allRepaired, undefined) &&
        !_defines(allRepaired, undefined)) {
      problems.add('The repair still calls $undefined(), which is not defined '
          'anywhere - the reported error is unchanged.');
    }

    // A repair that returns a fraction of the app replaced it.
    final originalSize = allOriginal.length;
    if (originalSize > 4000 &&
        allRepaired.length < (originalSize * 0.5).round()) {
      problems.add('The repair returned a much smaller app than it was given, '
          'which would remove working features.');
    }

    // Module syntax in a classic script hides every global from the page.
    if (RegExp(r'''<script[^>]*type\s*=\s*["']module''', caseSensitive: false)
            .hasMatch(html) &&
        !RegExp(r'''<script[^>]*type\s*=\s*["']module''', caseSensitive: false)
            .hasMatch(originalHtml)) {
      problems.add('The repair added ES module syntax, which breaks inline '
          'handlers.');
    }

    return RepairValidation(problems);
  }

  static bool _sameFiles(Map<String, String> a, Map<String, String> b) {
    final keys = a.keys.where((k) => !ProjectRepair.isPlatformFile(k)).toSet();
    final otherKeys =
        b.keys.where((k) => !ProjectRepair.isPlatformFile(k)).toSet();
    if (!_setEquals(keys, otherKeys)) return false;
    for (final key in keys) {
      if (a[key] != b[key]) return false;
    }
    return true;
  }

  static bool _setEquals(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  static bool _persists(String source) =>
      source.contains('localStorage') ||
      source.contains('iappyx.save') ||
      source.contains('iappyx.storage') ||
      source.contains('indexedDB');

  /// `x` from `ReferenceError: x is not defined` / `x is not defined`.
  static String? _undefinedName(String error) {
    final m = RegExp(r'''['"\s]([A-Za-z_$][\w$]*) is not defined''')
        .firstMatch(' ${error.trim()}');
    return m?.group(1);
  }

  /// True when [source] calls `name(...)`.
  static bool _calls(String source, String name) =>
      RegExp(r'\b' + RegExp.escape(name) + r'\s*\(').hasMatch(source);

  /// True when [name] is declared or attached to `window` somewhere in [source].
  static bool _defines(String source, String name) {
    final escaped = RegExp.escape(name);
    final patterns = [
      RegExp(r'\bfunction\s+' + escaped + r'\b'),
      RegExp(r'\b(?:var|let|const)\s+' + escaped + r'\b'),
      RegExp(r'\b' + escaped + r'\s*=\s*(?:function|\()'),
      RegExp(r'window\.' + escaped + r'\s*='),
      RegExp('window\\[[\'"]' + escaped + '[\'"]\\]\\s*='),
      RegExp(r'\bclass\s+' + escaped + r'\b'),
    ];
    return patterns.any((p) => p.hasMatch(source));
  }
}
