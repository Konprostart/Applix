/// Deterministic repairs that make a generated document behave like a native app
/// before any AI polish is attempted.
///
/// These are the failures the UI audit reports most often, and none of them needs
/// a model to fix: a missing `viewport-fit=cover`, a missing `theme-color`, and a
/// document that calls the UI kit without loading it. Fixing them here means they
/// cost nothing, are identical in preview and in the installed APK, and cannot
/// regress through a model rewrite.
///
/// Every repair is idempotent and additive: nothing that already exists is
/// rewritten or removed, and an app that is already correct is returned
/// unchanged.
library;

class DocumentRepair {
  /// UI kit globals (see `assets/applix-ui.js` and `UiAuditor.kitApi`).
  static const kitApi = <String>[
    'toast', 'showError', 'openSheet', 'closeAllSheets', 'hasOpenSheet',
    'confirmDialog', 'mountTabs', 'mountBottomNav', 'mountSegmented',
    'stagger', 'icon', 'mountIcons', 'sparkline', 'barChart', 'donut',
  ];

  /// Default dark background used by the shell; also the audit's expected value.
  static const defaultThemeColor = '#0B0B12';

  /// True when [html] is a whole document rather than a fragment.
  ///
  /// Repairs only make sense for a document. A fragment (`<p>x</p>`, a partial
  /// body, a project entry that is assembled later) must be returned untouched:
  /// wrapping it in a `<head>` would silently rewrite the app's markup, and the
  /// parse layer legitimately hands fragments to the sanitizer.
  static bool looksLikeDocument(String html) {
    final start = html.trimLeft().toLowerCase();
    return start.startsWith('<!doctype') || start.contains('<html');
  }

  /// Applies every deterministic repair and returns the result.
  ///
  /// Returns [html] unchanged when it is not a whole document - see
  /// [looksLikeDocument].
  static String apply(String html) {
    if (html.trim().isEmpty) return html;
    if (!looksLikeDocument(html)) return html;
    var out = html;
    out = ensureKitScript(out);
    out = ensureViewportCover(out);
    out = ensureThemeColor(out);
    out = ensureRootHeight(out);
    return out;
  }

  /// Loads `applix-ui.js` when the document calls a kit helper but never loads
  /// the kit. Without it every `icon()`, `toast()` or `donut()` call throws
  /// `ReferenceError` in the middle of the first render.
  static String ensureKitScript(String html) {
    if (hasKitScript(html)) return html;
    final needed = callsKitButDoesNotDefineIt(html);
    if (needed.isEmpty) return html;
    return _injectIntoHead(html, '<script src="applix-ui.js"></script>');
  }

  static bool hasKitScript(String html) => RegExp(
        r'''<script\b[^>]*\bsrc\s*=\s*["'][^"']*applix-ui\.js''',
        caseSensitive: false,
      ).hasMatch(html);

  /// Kit helpers used by [html] that are neither loaded nor defined locally.
  static List<String> callsKitButDoesNotDefineIt(String html) {
    if (hasKitScript(html)) return const [];
    final used = <String>[];
    for (final name in kitApi) {
      final n = RegExp.escape(name);
      final called = RegExp('(?:^|[^\\w.\$])$n\\s*\\(').hasMatch(html);
      if (!called) continue;
      final defined = RegExp('function\\s+$n\\s*\\(').hasMatch(html) ||
          RegExp('(?:const|let|var)\\s+$n\\s*=').hasMatch(html) ||
          RegExp('window\\.$n\\s*=').hasMatch(html);
      if (!defined) used.add(name);
    }
    return used;
  }

  /// Adds `viewport-fit=cover` and `user-scalable=no` to the existing viewport
  /// meta, or inserts the meta when it is missing entirely.
  static String ensureViewportCover(String html) {
    final meta = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
    for (final m in meta.allMatches(html)) {
      final tag = m.group(0)!;
      if ((_attr(tag, 'name') ?? '').toLowerCase() != 'viewport') continue;
      final content = _attr(tag, 'content') ?? '';
      var next = content;
      if (!next.contains('viewport-fit=cover')) {
        next = next.isEmpty ? 'width=device-width, initial-scale=1' : next;
        next = '$next, viewport-fit=cover';
      }
      if (!next.contains('user-scalable=no')) {
        next = '$next, user-scalable=no';
      }
      if (next == content) return html;
      final replaced = tag.replaceFirst(
        RegExp(r'''content\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)'''),
        'content="$next"',
      );
      return html.replaceRange(m.start, m.end, replaced);
    }
    return _injectIntoHead(
      html,
      '<meta name="viewport" content="width=device-width, initial-scale=1, '
      'viewport-fit=cover, user-scalable=no">',
    );
  }

  /// Adds `<meta name="theme-color">` so the system bars match the app.
  static String ensureThemeColor(String html) {
    final has = RegExp(r'''<meta\b[^>]*name\s*=\s*["']theme-color["']''',
            caseSensitive: false)
        .hasMatch(html);
    if (has) return html;
    return _injectIntoHead(
        html, '<meta name="theme-color" content="$defaultThemeColor">');
  }

  /// Gives the document a full-height root so a short page does not leave the
  /// WebView background (black) visible below the content.
  static String ensureRootHeight(String html) {
    if (RegExp(r'(?:^|[>}\s])html\s*,?\s*body\s*\{[^}]*min-height',
            caseSensitive: false, multiLine: true)
        .hasMatch(html)) {
      return html;
    }
    if (RegExp(r'body\s*\{[^}]*min-height', caseSensitive: false)
        .hasMatch(html)) {
      return html;
    }
    return _injectIntoHead(
      html,
      '<style data-applix-repair="root-height">'
      'html,body{min-height:100%;}</style>',
    );
  }

  // ── helpers ──

  /// Inserts [snippet] as the first child of `<head>`, or creates a head.
  static String _injectIntoHead(String html, String snippet) {
    final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
    if (head != null) {
      return html.replaceRange(head.end, head.end, '\n$snippet');
    }
    final htmlTag =
        RegExp(r'<html\b[^>]*>', caseSensitive: false).firstMatch(html);
    if (htmlTag != null) {
      final at = htmlTag.end;
      return html.replaceRange(at, at, '\n<head>\n$snippet\n</head>');
    }
    final doctype =
        RegExp(r'<!DOCTYPE[^>]*>', caseSensitive: false).firstMatch(html);
    if (doctype != null) {
      final at = doctype.end;
      return html.replaceRange(at, at, '\n<head>\n$snippet\n</head>');
    }
    return '<head>\n$snippet\n</head>\n$html';
  }

  static String? _attr(String tag, String attr) {
    final m = RegExp(
      '(?:^|\\s)${RegExp.escape(attr)}\\s*=\\s*'
      '(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
    ).firstMatch(tag);
    return m?.group(1) ?? m?.group(2) ?? m?.group(3);
  }
}
