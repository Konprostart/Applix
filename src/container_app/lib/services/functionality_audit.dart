/// Deterministic "does this app actually do anything?" audit.
///
/// The runtime gates in this project ask one question - did the app *paint*
/// without throwing? A static mockup answers yes. It renders perfect text, has
/// no JavaScript errors, and every one of its six controls is dead. Version
/// 0.9.19 shipped exactly that shape as a successful app: a generated document
/// that looked finished and could not do anything.
///
/// This audit is the missing question. It is deliberately conservative: it only
/// flags shapes that cannot possibly work, so a false positive never blocks a
/// real app. Everything here is pure Dart and has no Flutter dependency, so the
/// exact same rules run in the app, in CI and in the quality benchmark's parity
/// test.
///
/// Blocking rules:
///   * `no-behavior`     - the document has no application JavaScript at all.
///   * `dead-controls`   - it has controls, but nothing binds a single handler.
///   * `image-interface` - the visible interface is an image, not UI.
///   * `missing-script`  - it loads a script file the project does not contain.
library;

class FunctionalityIssue {
  final String code;
  final String message;

  /// True when the shape cannot work at all and the app must not be built.
  ///
  /// `no-persistence` is advisory: an app can legitimately store its records in
  /// the device calendar, a SQLite file or a remote server, so a missing
  /// `iappyx.save` is a strong hint worth a repair pass, never a hard block.
  final bool blocking;

  const FunctionalityIssue(this.code, this.message, {this.blocking = true});

  @override
  String toString() => '$code: $message';
}

class FunctionalityAudit {
  /// Script files the platform injects around the app. They are behaviour, but
  /// they are not the app's behaviour: the kit draws sheets and charts, it does
  /// not decide what a button means. An app that ships only these is static.
  static bool isPlatformScript(String src) {
    final s = src.trim().toLowerCase();
    if (s.isEmpty) return true;
    return s.contains('applix-ui.js') ||
        s.contains('applix-runtime') ||
        s.contains('applix-ui.');
  }

  static final RegExp _scriptTag =
      RegExp(r'<script\b([^>]*)>([\s\S]*?)</script>', caseSensitive: false);

  static final RegExp _srcAttr = RegExp(
    r'''\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    caseSensitive: false,
  );

  /// Markup controls that exist to be acted on.
  static final RegExp _buttonTag = RegExp(r'<button\b', caseSensitive: false);
  static final RegExp _activeInput = RegExp(
    r'''<input\b[^>]*\btype\s*=\s*["']?(?:button|submit|reset|checkbox|radio|range)''',
    caseSensitive: false,
  );
  static final RegExp _selectTag = RegExp(r'<select\b', caseSensitive: false);
  static final RegExp _buttonRole =
      RegExp(r'''\brole\s*=\s*["']button["']''', caseSensitive: false);
  static final RegExp _textInput = RegExp(
    r'''<input\b[^>]*\btype\s*=\s*["']?(?:text|search|number|email|tel|url|date|time|datetime-local)''',
    caseSensitive: false,
  );
  static final RegExp _textareaTag =
      RegExp(r'<textarea\b', caseSensitive: false);

  static final RegExp _inlineHandler =
      RegExp(r'''<[^>]+\son[a-z]+\s*=\s*["']''', caseSensitive: false);

  /// Any binding of app behaviour to an event. Delegated listeners count: an
  /// app may bind one handler on a container for every row it renders.
  static final RegExp _handlerEvidence = RegExp(
    r'''addEventListener\s*\(\s*['"](?:click|submit|input|change|keydown|keyup|pointerdown|pointerup|touchstart|touchend|submit)'''
    r'''|\.on(?:click|submit|input|change|keydown|pointerdown|touchstart|touchend)\s*='''
    r'''|\.on(?:click|submit|input|change)\s*=\s*(?:async\s*)?(?:function|\()'''
    r'''|on(?:click|submit|input|change)\s*=\s*(?:async\s*)?(?:function|\(|[\w$]+\s*=>)''',
    caseSensitive: false,
  );

  /// State that survives a restart, or that proves the DOM is driven by data.
  /// Device-backed stores (`sqlite`, a contacts list) count: the record lives
  /// outside the WebView and does not need `iappyx.save`.
  static final RegExp _persistence = RegExp(
    r'''iappyx\.save|applix\.save|localStorage\.setItem|sessionStorage\.setItem'''
    r'''|indexedDB|idb\.open|sqlite\.|\.query\(|iappyx\.load|applix\.load''',
    caseSensitive: false,
  );

  /// A control that creates, edits or removes a record. Only an app with one of
  /// these is expected to persist anything: a read-only list (device contacts,
  /// a log viewer) has no user data of its own to save.
  static final RegExp _mutatingControl = RegExp(
    r'''<(?:button|a)\b[^>]*>[^<]{0,80}\b(?:add|new|create|save|delete|edit|remove|update|clear)\b'''
    r'''|\.innerHTML\s*\+?=\s*[^;]*<li''',
    caseSensitive: false,
  );

  static final RegExp _listContainer = RegExp(
    r'''<ul\b|<ol\b|<tbody\b|\bid\s*=\s*["'](?:list|items|rows|entries|results)["']|ax-list|ax-row''',
    caseSensitive: false,
  );

  static final RegExp _bodyBlock =
      RegExp(r'<body\b[^>]*>([\s\S]*?)</body>', caseSensitive: false);

  static final RegExp _imgTag = RegExp(r'<img\b', caseSensitive: false);

  static final RegExp _comment = RegExp(r'<!--[\s\S]*?-->');

  /// Inline scripts the platform injects into every app. They must be ignored:
  /// the runtime guard alone contains `addEventListener` calls, which would
  /// otherwise make every static page look like it binds handlers.
  static const platformScriptIds = <String>{
    'applix-runtime',
    'applix-handler-bind',
  };

  /// Every application script (inline or a project file), excluding the
  /// platform's own scripts.
  ///
  /// [missing] receives the `src` of scripts the project does not contain.
  static String applicationCode(
    String html,
    Map<String, String> files, {
    List<String>? missing,
  }) {
    final buffer = StringBuffer();
    for (final match in _scriptTag.allMatches(html)) {
      final attrs = match.group(1) ?? '';
      final inline = match.group(2) ?? '';
      final id = _attrValue(attrs, 'id');
      if (id != null && platformScriptIds.contains(id)) continue;
      final src = _srcValue(attrs);
      if (src == null) {
        buffer.writeln(inline);
        continue;
      }
      if (isPlatformScript(src)) continue;
      final key = _normaliseSrc(src);
      final file = files[key] ?? files[src];
      if (file != null) {
        buffer.writeln(file);
      } else {
        // A relative script the project does not ship is a 404 at runtime, not
        // behaviour. Vendored CDN scripts are external and cannot be inspected;
        // treat those as unknown rather than missing.
        if (!_isExternal(src)) missing?.add(src);
      }
    }
    return buffer.toString();
  }

  /// Runs every rule. An empty list means the app can be shown to behave.
  static List<FunctionalityIssue> audit(
    String html, {
    Map<String, String> files = const {},
  }) {
    final issues = <FunctionalityIssue>[];
    if (html.trim().isEmpty) {
      return const [
        FunctionalityIssue('no-behavior', 'The document is empty.'),
      ];
    }

    final missing = <String>[];
    final code = applicationCode(html, files, missing: missing);
    final hasInlineHandler = _inlineHandler.hasMatch(html);
    final binds = _handlerEvidence.hasMatch(code) || hasInlineHandler;

    final buttons = _buttonTag.allMatches(html).length +
        _buttonRole.allMatches(html).length +
        _activeInput.allMatches(html).length +
        _selectTag.allMatches(html).length;
    final hasForm = _textInput.hasMatch(html) || _textareaTag.hasMatch(html);

    for (final src in missing) {
      issues.add(FunctionalityIssue(
        'missing-script',
        'The app loads "$src" but the project does not contain that file, so '
            'none of its behaviour exists. Ship the file, or remove the tag and '
            'put the code somewhere that runs.',
      ));
    }

    // Rule 1 - no application JavaScript at all. Nothing in this document can
    // react to a tap, whatever it looks like.
    if (code.replaceAll(RegExp(r'\s+'), '').length < 40 && !hasInlineHandler) {
      issues.add(const FunctionalityIssue(
        'no-behavior',
        'The app has no JavaScript of its own. It is a static page: it can be '
            'looked at but not used. Every button, form and list needs code that '
            'reads and writes state.',
      ));
    }

    // Rule 2 - controls exist, but nothing is bound to any event.
    if ((buttons > 0 || hasForm) && !binds && missing.isEmpty) {
      issues.add(FunctionalityIssue(
        'dead-controls',
        'The app has $buttons control(s) and not one event handler, so every '
            'tap does nothing. Bind a click/submit/input handler to each action, '
            'or remove the control entirely.',
      ));
    }

    // Rule 2b - handlers exist, but every one of them is empty. `onclick=""`,
    // `() => {}` and `addEventListener('click', function () {})` look like
    // behaviour to a regex over the source and do nothing when tapped; this is
    // how a mockup pretends to be interactive.
    final handlerBodies = _handlerBodies(code, html);
    if ((buttons > 0 || hasForm) &&
        handlerBodies.isNotEmpty &&
        handlerBodies.every((body) => body.trim().isEmpty)) {
      issues.add(const FunctionalityIssue(
        'empty-handlers',
        'Every event handler in this app is empty, so taps still do nothing. '
            'Point each control at a function that changes state and re-renders '
            'the list, opens a sheet or navigates.',
      ));
    }

    // Rule 3 - an image where the interface should be.
    if (_imageIsInterface(html, buttons: buttons)) {
      issues.add(const FunctionalityIssue(
        'image-interface',
        'The visible interface is an image. A screenshot, mockup or picture can '
            'never be an app: it has no controls, no data and no behaviour. '
            'Build the interface from real HTML elements (.ax-card, .ax-btn, '
            '.ax-input, .ax-list) and never use an image as the screen.',
      ));
    }

    // Rule 4 - a data app must survive a restart. Only a document that clearly
    // owns records is checked: a list, plus a control that creates or removes
    // one. A read-only viewer of device data has nothing of its own to save.
    final dataShaped = _listContainer.hasMatch(html) &&
        (_mutatingControl.hasMatch(html) || html.contains('confirmDialog(')) &&
        !_persistence.hasMatch(code);
    if (dataShaped) {
      issues.add(const FunctionalityIssue(
        'no-persistence',
        'This is a record app (a list plus an add/edit/delete control) but '
            'nothing is saved. Data must survive a restart: call iappyx.save() '
            'on every mutation and iappyx.load() before the first render.',
        blocking: false,
      ));
    }

    return issues;
  }

  static bool passes(String html, {Map<String, String> files = const {}}) =>
      audit(html, files: files).isEmpty;

  /// The subset that makes the document impossible to use. This is what blocks
  /// a build; advisory issues only trigger a repair attempt.
  static List<FunctionalityIssue> blockingIssues(
    String html, {
    Map<String, String> files = const {},
  }) =>
      audit(html, files: files).where((i) => i.blocking).toList();

  /// True when the app talks to a hardware/OS bridge by namespace (camera,
  /// location, device, sms, ...). Those buttons legitimately change nothing in
  /// the DOM - they open a picker or vibrate - so a "no click did anything"
  /// runtime finding must not block them. Storage calls (`iappyx.save/load`)
  /// do not count: every data app has them and they still must respond.
  static bool usesNativeBridge(String html) => RegExp(
        r'\biappyx\.(?!save\b|load\b|remove\b|clear\b)[a-z][a-zA-Z0-9]*\.',
      ).hasMatch(html);

  /// True when the app is capable of doing something, whatever its design.
  static bool canBuild(String html, {Map<String, String> files = const {}}) =>
      blockingIssues(html, files: files).isEmpty;

  /// True when the body is essentially one picture.
  static bool _imageIsInterface(String html, {required int buttons}) {
    final body = _bodyBlock.firstMatch(html);
    final inner = body?.group(1) ?? html;
    final withoutCode = inner
        .replaceAll(
            RegExp(r'<script\b[\s\S]*?</script>', caseSensitive: false), '')
        .replaceAll(
            RegExp(r'<style\b[\s\S]*?</style>', caseSensitive: false), '')
        .replaceAll(_comment, '')
        .replaceAll(RegExp(r'<svg\b[\s\S]*?</svg>', caseSensitive: false), '');
    if (_imgTag.allMatches(withoutCode).isEmpty) return false;
    final text = withoutCode
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Decorative images next to real content are fine. A picture with almost no
    // text, no svg iconography and no controls is the screen itself.
    return text.length < 40 && buttons == 0;
  }

  /// Formats violations for the repair prompt.
  static String formatIssues(List<FunctionalityIssue> issues) {
    final buffer = StringBuffer();
    for (final issue in issues) {
      buffer.writeln('- ${issue.message}');
    }
    return buffer.toString();
  }

  /// The instruction block for the automatic functionality repair pass.
  ///
  /// It asks for behaviour only: the design already exists, and rewriting it
  /// wastes the output budget on markup again.
  static String buildRepairMessage(List<FunctionalityIssue> issues,
      {String? request, List<String> requirements = const []}) {
    final buffer = StringBuffer();
    buffer.writeln('Your app is a static mockup: it renders, but it cannot be '
        'used. That is a failed generation, not a finished app.');
    buffer.writeln();
    buffer.writeln('Fix exactly these problems:');
    buffer.write(formatIssues(issues));
    buffer.writeln();
    buffer.writeln('Keep the existing layout, copy and styling - change only '
        'what is needed so the app actually works:');
    buffer
        .writeln('- every control calls a real function that changes state and '
            're-renders; no control is decoration');
    buffer.writeln('- a form validates, saves and updates what it edits');
    buffer.writeln('- destructive actions ask for confirmation first');
    buffer.writeln('- data the app collects is saved with iappyx.save() and '
        'restored on start, so it survives a restart');
    buffer.writeln('- every screen the app already has is reachable');
    buffer.writeln('Add navigation, CRUD or search ONLY where this app has '
        'screens or records that need them. Do not turn a single-purpose tool '
        'into a dashboard.');
    if (requirements.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('The original request must still be satisfied in full:');
      for (final requirement in requirements) {
        buffer.writeln('- $requirement');
      }
    }
    if (request != null && request.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('Original request (verbatim, authoritative):');
      buffer.writeln(request.trim());
    }
    buffer.writeln('If the app is larger than one answer, return it as one '
        'project JSON block with index.html plus src/app.js so no part is cut.');
    buffer.writeln('Never use an image as the interface.');
    return buffer.toString();
  }

  // ── helpers ──

  static final RegExp _handlerOpener = RegExp(
    r'''addEventListener\s*\(\s*['"][a-z]+['"]\s*,\s*(?:async\s*)?function\s*\([^)]*\)\s*\{'''
    r'''|\.on(?:click|submit|input|change)\s*=\s*(?:async\s*)?function\s*\([^)]*\)\s*\{'''
    r'''|\.on(?:click|submit|input|change)\s*=\s*\([^)]*\)\s*=>\s*\{''',
    caseSensitive: false,
  );

  static final RegExp _inlineHandlerBody = RegExp(
    r'''\son[a-z]+\s*=\s*"([^"]*)"''',
    caseSensitive: false,
  );

  /// The body of every handler the app binds, so "all of them are empty" can be
  /// detected. Braceless arrow bodies are not collected: they always do
  /// something unless they are `{}`, which is collected.
  static List<String> _handlerBodies(String code, String html) {
    final bodies = <String>[];
    for (final match in _handlerOpener.allMatches(code)) {
      var i = match.end;
      var depth = 1;
      final start = i;
      while (i < code.length && depth > 0) {
        final c = code.codeUnitAt(i);
        if (c == 0x7B) {
          depth++;
        } else if (c == 0x7D) {
          depth--;
        }
        i++;
      }
      bodies.add(code.substring(start, depth == 0 ? i - 1 : i));
    }
    for (final match in _inlineHandlerBody.allMatches(html)) {
      bodies.add(_stripNoOp(match.group(1) ?? ''));
    }
    return bodies;
  }

  /// `return false`, `return;` and `void 0` are how a mockup writes a handler
  /// that is syntactically present and behaviourally absent.
  static String _stripNoOp(String body) {
    var out = body.trim();
    out = out.replaceAll(RegExp(r'\breturn\b'), '');
    out = out.replaceAll(RegExp(r'\b(?:false|true|null|undefined|void)\b'), '');
    out = out.replaceAll(RegExp(r'[;\s]'), '');
    out = out.replaceAll('0', '');
    return out;
  }

  static String? _srcValue(String attrs) {
    final m = _srcAttr.firstMatch(attrs);
    if (m == null) return null;
    final value = m.group(1) ?? m.group(2) ?? m.group(3) ?? '';
    return value.trim();
  }

  static String? _attrValue(String attrs, String name) {
    final m = RegExp(
      '(?:^|\\s)${RegExp.escape(name)}\\s*=\\s*'
      '(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
      caseSensitive: false,
    ).firstMatch(attrs);
    return m?.group(1) ?? m?.group(2) ?? m?.group(3);
  }

  static String _normaliseSrc(String src) {
    var s = src.trim();
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    return s;
  }

  static bool _isExternal(String src) {
    final s = src.trim().toLowerCase();
    return s.startsWith('http://') ||
        s.startsWith('https://') ||
        s.startsWith('//') ||
        s.startsWith('data:');
  }
}
