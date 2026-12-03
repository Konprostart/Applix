/// Static "does this look like a native app?" audit for generated HTML.
///
/// The rules are deliberately conservative: they only flag things that are
/// clearly wrong, so a false positive never makes an app worse.
library;

import 'dev_text_sanitizer.dart';

class UiViolation {
  final String code;
  final String message;

  const UiViolation(this.code, this.message);

  @override
  String toString() => '$code: $message';
}

class UiAuditor {
  static final RegExp _headingPattern =
      RegExp(r'<h([1-6])(\s[^>]*)?>([\s\S]*?)</h\1\s*>', caseSensitive: false);

  static final RegExp _bodyBlock =
      RegExp(r'<body\b[^>]*>([\s\S]*?)</body>', caseSensitive: false);
  static final RegExp _bodyVisibleMarkup = RegExp(
      r'<(button|input|select|textarea|img|canvas|svg|video|table|ul|ol|form|h[1-6]|p)\b',
      caseSensitive: false);

  /// Audits an HTML document and returns the violations that were found.
  static List<UiViolation> audit(String html) {
    final issues = <UiViolation>[];
    if (html.trim().isEmpty) return issues;

    final lower = html.toLowerCase();
    final hasViewport =
        lower.contains('name="viewport"') || lower.contains("name='viewport'");
    final viewportBlock = _metaContent(lower, 'viewport');

    if (!hasViewport) {
      issues.add(const UiViolation('viewport',
          'Missing <meta name="viewport"> - the app will not fit the screen.'));
    } else if (!viewportBlock.contains('viewport-fit=cover')) {
      issues.add(const UiViolation('viewport-fit',
          'The viewport meta needs viewport-fit=cover so the app can draw around notches.'));
    }

    if (hasViewport && !viewportBlock.contains('user-scalable=no')) {
      issues.add(const UiViolation('user-scalable',
          'Add user-scalable=no to the viewport - native apps do not pinch-zoom.'));
    }

    if (!lower.contains('name="theme-color"') &&
        !lower.contains("name='theme-color'")) {
      issues.add(const UiViolation('theme-color',
          'Add <meta name="theme-color" content="#0B0B12"> so the system bars match the app.'));
    }

    if (lower.contains('-apple-system') && !lower.contains('system-ui')) {
      issues.add(const UiViolation('font',
          'Use the Android font stack (system-ui, Roboto) instead of -apple-system.'));
    }

    // A developer text (changelog, "what's new", release notes) is never part
    // of the app the user sees. The same text is removed deterministically
    // before the app is built - see DevTextSanitizer.
    for (final match in _headingPattern.allMatches(html)) {
      if (DevTextSanitizer.isDevText(match.group(3) ?? '')) {
        issues.add(const UiViolation(
          'developer-text',
          'The app contains a developer text (changelog, release notes or a '
              'list of changes) - it must not be part of the app the user sees.',
        ));
        break;
      }
    }

    if (!lower.contains('ax-')) {
      issues.add(const UiViolation('ui-kit',
          'The app does not use the Applix UI Kit classes - build it from .ax-* components.'));
    }

    if (lower.contains('<button') &&
        !lower.contains('ax-btn') &&
        !lower.contains('min-height') &&
        !lower.contains('min-height:44') &&
        !lower.contains('min-height:48')) {
      issues.add(const UiViolation('touch-target',
          'Buttons need a 48px touch target - use the .ax-btn class.'));
    }

    if (lower.contains('<input') &&
        !lower.contains('ax-input') &&
        !lower.contains('ax-field')) {
      issues.add(const UiViolation('input',
          'Text inputs should use the .ax-input class for consistent styling.'));
    }

    if (lower.contains('position:fixed') &&
        lower.contains('top:0') &&
        !lower.contains('safe-area-inset') &&
        !lower.contains('--ax-safe-top')) {
      issues.add(const UiViolation('safe-area',
          'A fixed element sits at top:0 - pad it with var(--ax-safe-top) so it is not under the status bar.'));
    }

    // The shape behind most black screens: a first paint that is nothing but an
    // empty container, with all markup left to a script that can fail or run
    // late. The screen must carry its own content from the first frame.
    final body = _bodyBlock.firstMatch(html);
    if (body != null) {
      final inner = (body.group(1) ?? '')
          .replaceAll(
              RegExp(r'<script\b[\s\S]*?</script>', caseSensitive: false), '')
          .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
      final text = inner
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll(RegExp(r'\s+'), '');
      if (text.isEmpty && !_bodyVisibleMarkup.hasMatch(inner)) {
        issues.add(const UiViolation(
          'first-paint',
          'The <body> has nothing to show before JavaScript runs. Render the top bar, '
              'the main content and the primary action as real markup, then enhance '
              'them - an empty container is a black screen when the script fails.',
        ));
      }
    }

    if (!lower.contains('ax-empty') &&
        (lower.contains('innerhtml') || lower.contains('appendchild')) &&
        !lower.contains('ax-skeleton')) {
      issues.add(const UiViolation('states',
          'Add empty and loading states (.ax-empty, .ax-skeleton) - native apps always have them.'));
    }

    issues.addAll(_undefinedHelpers(html));

    return issues;
  }

  /// Globals `applix-ui.js` really exposes. Mirrored from the kit and enforced
  /// by `tools/check_ui_kit.py`, so this list cannot silently drift from it.
  static const kitApi = <String>{
    'toast',
    'showError',
    'openSheet',
    'closeAllSheets',
    'hasOpenSheet',
    'confirmDialog',
    'mountTabs',
    'mountBottomNav',
    'mountSegmented',
    'mountScreens',
    'stagger',
    'icon',
    'mountIcons',
    'sparkline',
    'barChart',
    'donut',
  };

  /// Names that look like a kit overlay helper but are not on the API. The
  /// model invents these ("closeAllSheets", "closeSheets", "showModal") and the
  /// call throws a ReferenceError inside a click handler, which leaves the
  /// overlay on screen and the app frozen.
  static final RegExp _helperShaped = RegExp(
      r'^(?:close|open|show|hide|dismiss|toggle)(?:All)?'
      r'(?:Sheet|Sheets|Modal|Modals|Dialog|Dialogs|Overlay|Overlays|Popup|Popups)\w*$');
  static final RegExp _overlayShaped =
      RegExp(r'\w*(?:Sheet|Modal|Toast|Dialog|Overlay|Popup)$');

  /// Finds calls to a function that is neither defined in the document nor
  /// provided by a script the document loads.
  static List<UiViolation> _undefinedHelpers(String html) {
    final issues = <UiViolation>[];
    final loadsKit = RegExp(
      r'''(?:src|from)\s*=\s*["'][^"']*applix-ui\.js''',
      caseSensitive: false,
    ).hasMatch(html);

    final called = <String>{};
    for (final match
        in RegExp(r'(?:^|[^\w.$])([A-Za-z_$][\w$]*)\s*\(').allMatches(html)) {
      final name = match.group(1);
      if (name != null) called.add(name);
    }

    bool definedLocally(String name) {
      final n = RegExp.escape(name);
      return RegExp(r'\bfunction\s+' + n + r'\s*\(').hasMatch(html) ||
          RegExp(r'\b(?:const|let|var)\s+' + n + r'\s*=').hasMatch(html) ||
          RegExp(r'\bwindow\.' + n + r'\s*=').hasMatch(html) ||
          RegExp(r'\b' + n + r'\s*=\s*(?:async\s*)?function').hasMatch(html);
    }

    for (final name in called) {
      if (definedLocally(name)) continue;
      if (!loadsKit && kitApi.contains(name)) {
        issues.add(UiViolation(
          'kit-not-loaded',
          'The app calls $name() from the UI kit but never loads it. Add '
              '<script src="applix-ui.js"></script> in <head> before the script '
              'that calls it, or stop using the helper.',
        ));
        continue;
      }
      final looksLikeKit = !kitApi.contains(name) &&
          (_helperShaped.hasMatch(name) || _overlayShaped.hasMatch(name));
      if (looksLikeKit) {
        issues.add(UiViolation(
          'undefined-helper',
          'The app calls $name(), which exists nowhere - that is a '
              'ReferenceError that freezes the screen. The overlay helpers are '
              'openSheet(), closeAllSheets() and hasOpenSheet(); otherwise '
              'define function $name() { ... } before the first call.',
        ));
      }
    }
    return issues;
  }

  /// Content of `<meta name="name">`, independent of attribute order and of
  /// single/double quotes. The old matcher only understood `name="..."` before
  /// `content` and produced false positives for reversed or unquoted attributes.
  static String _metaContent(String lowerHtml, String name) {
    for (final tag in RegExp(r'<meta\b[^>]*>').allMatches(lowerHtml)) {
      final raw = tag.group(0)!;
      final metaName = _attrValue(raw, 'name');
      if (metaName != null && metaName.toLowerCase() == name.toLowerCase()) {
        return _attrValue(raw, 'content') ?? '';
      }
    }
    return '';
  }

  static String? _attrValue(String tag, String attr) {
    final re = RegExp(
      '(?:^|\\s)${RegExp.escape(attr)}\\s*=\\s*'
      '(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
    );
    final m = re.firstMatch(tag);
    return m?.group(1) ?? m?.group(2) ?? m?.group(3);
  }

  /// How much professional application structure [html] has, as a small count of
  /// independent signals (0-6).
  ///
  /// The polish pass used to accept a rewrite only when it fixed *more audit
  /// violations*, which meant a rewrite that added real navigation, persistence
  /// or a chart but left one cosmetic rule alone was thrown away. This score is
  /// the second half of that gate: structure may never get worse either.
  static int structureScore(String html) {
    final lower = html.toLowerCase();
    var score = 0;
    // Screens: an explicit router or several screen containers.
    if (lower.contains('mountscreens(') ||
        RegExp(r'class="[^"]*\bax-screen\b').allMatches(lower).length >= 2) {
      score++;
    }
    // Persistence with a read and a write.
    if ((lower.contains('iappyx.save') || lower.contains('applix.save')) &&
        (lower.contains('iappyx.load') || lower.contains('applix.load'))) {
      score++;
    }
    // A real chart.
    if (lower.contains('donut(') ||
        lower.contains('barchart(') ||
        lower.contains('sparkline(') ||
        lower.contains('<canvas') ||
        lower.contains('ax-chart')) {
      score++;
    }
    // An empty state.
    if (lower.contains('ax-empty')) score++;
    // Search or filters.
    if (lower.contains('ax-search') ||
        lower.contains('type="search"') ||
        lower.contains('ax-segmented') ||
        lower.contains('ax-chip')) {
      score++;
    }
    // Theme handling.
    if (lower.contains('data-applix-theme') ||
        lower.contains('prefers-color-scheme') ||
        lower.contains('theme-color')) {
      score++;
    }
    return score;
  }

  /// Formats the violations for an AI repair prompt.
  static String formatIssues(List<UiViolation> issues) {
    if (issues.isEmpty) return '';
    final buffer = StringBuffer();
    for (final issue in issues) {
      buffer.writeln('- ${issue.message}');
    }
    return buffer.toString();
  }

  /// The instruction block used for the automatic polish pass.
  static String buildPolishMessage(List<UiViolation> issues,
      {String? request, List<String> requirements = const []}) {
    final buffer = StringBuffer();
    buffer.writeln(
        'The app you produced does not look like a native Android app yet.');
    buffer.writeln(
        'Fix exactly these problems, keep every feature and every bridge call working,');
    buffer.writeln('and return the complete updated HTML file:');
    buffer.writeln();
    buffer.write(formatIssues(issues));
    buffer.writeln();
    buffer.writeln(
        'This is a presentation pass. Do not change what the app does:');
    buffer.writeln(
        '- keep every screen, control, field and flow that already works');
    buffer.writeln('- do not add a feature the user did not ask for');
    buffer.writeln(
        '- do not replace the requested layout with a generic dashboard');
    buffer.writeln();
    buffer.writeln('Apply these only where the app already has that content:');
    buffer.writeln(
        '- screens: switch them with mountScreens() over <section class="ax-screen">,');
    buffer.writeln('  never with ad-hoc booleans');
    buffer.writeln('- a list gets an .ax-empty state for zero rows');
    buffer.writeln(
        '- a create/edit form opens in openSheet() and reports invalid input with showError()');
    buffer.writeln(
        '- data the app collects is saved with iappyx.save() and restored on start');
    buffer.writeln(
        '- numbers get .ax-num; a chart appears only where the app shows values over time');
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
    return buffer.toString();
  }
}
