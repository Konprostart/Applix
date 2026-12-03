/// Keeps generated scripts valid for the classic `<script>` they run in.
///
/// Models sometimes write ES module syntax (`export function ...`, or load
/// `applix-ui.js` - which is a module - with a plain `<script src>`). The
/// browser then fails with `Uncaught SyntaxError: Unexpected token 'export'`
/// and no button gets wired up.
///
/// Rules applied to every model answer, every preview load and every build:
///   * a classic script that still contains `export` loses the keyword - the
///     declarations stay global, so inline handlers keep working;
///   * a classic script that needs `import`, or a classic `<script src>` that
///     points at a module, is switched to `type="module"` and followed by a
///     small glue module that exposes its exports on `window`, so classic code
///     can still call them.
///
/// Both decisions are made on a **token stream**, never on raw text. See
/// [JsLexer]: a regex that looks for `import ... from "` also matches a
/// sentence in a comment, and turning such a script into a module hides every
/// top-level function from the document - every `onclick` in the app then dies
/// with `ReferenceError: ... is not defined` while the page still paints.
library;

import 'document_repair.dart';
import 'js_lexer.dart';

class ScriptNormalization {
  final String html;
  final Map<String, String> files;

  const ScriptNormalization(this.html, this.files);
}

class ScriptSanitizer {
  static final RegExp _scriptTag =
      RegExp(r'<script\b([^>]*)>([\s\S]*?)</script>', caseSensitive: false);
  static final RegExp _srcAttr = RegExp(
      r'''\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
      caseSensitive: false);
  static final RegExp _moduleAttr =
      RegExp(r'''\btype\s*=\s*["']?module["']?''', caseSensitive: false);
  static final RegExp _typeAttr = RegExp(
      r'''\s+type\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)''',
      caseSensitive: false);

  /// True when [code] contains a real `import` **statement**.
  ///
  /// Comments, string literals, template literals, regex literals, property
  /// names (`obj.import`), object keys and the classic-script-legal forms
  /// `import(...)` / `import.meta` do not count.
  static bool hasImports(String code) => _scan(code).hasImport;

  /// True when [code] contains a real `export` keyword.
  static bool hasExports(String code) => _scan(code).hasExport;

  static _JsScan _scan(String code) {
    final cached = _cache[code];
    if (cached != null) return cached;
    final scan = _JsScan.of(JsLexer.tokenize(code));
    if (_cache.length > 8) _cache.clear();
    _cache[code] = scan;
    return scan;
  }

  /// Memoizes the token scan for the few files a document loads repeatedly
  /// (`applix-ui.js` is normalized on every preview load and every build).
  static final Map<String, _JsScan> _cache = {};

  /// Removes module export syntax, keeping the declarations themselves.
  ///
  /// Token-driven: `export` inside a comment, a string, a template literal or a
  /// regex literal is left untouched, and so is `{ export: 1 }` or `a.export`.
  static String stripExports(String code) {
    if (!code.contains('export')) return code;
    final tokens = JsLexer.tokenize(code);
    final edits = <_Edit>[];

    for (var i = 0; i < tokens.length; i++) {
      if (!JsLexer.isExportKeyword(tokens, i)) continue;
      final token = tokens[i];
      final next = tokens[i + 1];

      // `export default function|class|async ...` - drop the two keywords.
      if (next.type == JsTokenType.identifier && next.text == 'default') {
        final after = i + 2 < tokens.length ? tokens[i + 2] : null;
        if (after != null &&
            after.type == JsTokenType.identifier &&
            (after.text == 'function' ||
                after.text == 'class' ||
                after.text == 'async')) {
          edits.add(_Edit(token.start, next.end, ''));
        } else {
          edits.add(_Edit(token.start, next.end, 'var defaultExport ='));
        }
        i++;
        continue;
      }

      // `export { a, b };` and `export * from 'x';` - drop the whole statement.
      if (next.isOperator('{') || next.isOperator('*')) {
        var j = i + 1;
        var depth = 0;
        var end = next.end;
        for (; j < tokens.length; j++) {
          final tk = tokens[j];
          if (tk.isOperator('{')) depth++;
          if (tk.isOperator('}')) {
            depth--;
            if (depth == 0) {
              end = tk.end;
              break;
            }
          }
          if (next.isOperator('*')) {
            if (tk.type == JsTokenType.string) {
              end = tk.end;
              break;
            }
            if (tk.isOperator(';')) {
              end = tk.end;
              break;
            }
          }
        }
        final semi = j + 1 < tokens.length ? tokens[j + 1] : null;
        if (semi != null && semi.isOperator(';') && semi.start == end) {
          end = semi.end;
        }
        edits.add(_Edit(token.start, end, ''));
        i = j;
        continue;
      }

      // `export function|class|const|let|var|async ...` - drop the keyword.
      edits.add(_Edit(token.start, next.start, ''));
    }

    if (edits.isEmpty) return code;
    return _applyEdits(code, edits);
  }

  static String _applyEdits(String code, List<_Edit> edits) {
    edits.sort((a, b) => a.start.compareTo(b.start));
    final out = StringBuffer();
    var cursor = 0;
    for (final edit in edits) {
      if (edit.start < cursor) continue; // overlapping edits: keep the first
      out.write(code.substring(cursor, edit.start));
      out.write(edit.replacement);
      cursor = edit.end;
    }
    out.write(code.substring(cursor));
    return out.toString();
  }

  /// Normalizes every classic script of [html] and of the project [files]
  /// (paths relative to the entry, e.g. `src/app.js`).
  static ScriptNormalization normalize(String html, Map<String, String> files) {
    final updated = Map<String, String>.from(files);
    final out = StringBuffer();
    var last = 0;
    for (final m in _scriptTag.allMatches(html)) {
      out.write(html.substring(last, m.start));
      last = m.end;
      final whole = m.group(0)!;
      final attrs = m.group(1) ?? '';
      final body = m.group(2) ?? '';
      if (_moduleAttr.hasMatch(attrs)) {
        out.write(whole);
        continue;
      }

      final src = _srcOf(attrs)?.trim();
      if (src != null && src.isNotEmpty) {
        final key = _fileKey(src, updated);
        if (key != null) {
          final code = updated[key]!;
          final scan = _scan(code);
          if (scan.hasImport) {
            out.write(_asModule(whole));
            out.write(_glue(src));
            continue;
          }
          if (scan.hasExport) {
            // Declarations stay global once `export` is gone, so the tag can
            // remain a classic script.
            updated[key] = stripExports(code);
          }
        }
        out.write(whole);
        continue;
      }

      final bodyScan = _scan(body);
      if (bodyScan.hasImport) {
        out.write(_asModule(whole));
        continue;
      }
      if (bodyScan.hasExport) {
        out.write(whole.replaceFirst(body, stripExports(body)));
        continue;
      }
      out.write(whole);
    }
    out.write(html.substring(last));
    // Deterministic repairs last: they add meta tags and, when the app calls the
    // UI kit without loading it, the kit script itself. Idempotent, so running
    // this again on an already-repaired document changes nothing.
    return ScriptNormalization(
        bindInlineHandlers(ensureVisibleContent(
            ensureVisibilityGuard(DocumentRepair.apply(out.toString())))),
        updated);
  }

  static final RegExp _bodyBlock =
      RegExp(r'<body\b[^>]*>([\s\S]*?)</body>', caseSensitive: false);
  static final RegExp _hiddenRoot = RegExp(
      r'((?:^|[>},\s])(?:html|body|main|#app|#root)\s*\{[^}]*?)display\s*:\s*none',
      caseSensitive: false,
      multiLine: true);
  static final RegExp _controlTag = RegExp(
      r'<(button|input|select|textarea|img|canvas|svg|table|ul|ol|form|a|video|iframe)\b',
      caseSensitive: false);

  /// Option C: a document must show something on the first frame.
  ///
  /// * A root container (`html`, `body`, `main`, `#app`, `#root`) styled with
  ///   `display: none` is switched to `display: block`.
  /// * A `<body>` with no visible text, no controls and **no script** gets a
  ///   visible card that says the screen came back empty.
  ///
  /// A body that only holds an empty container plus a script is NOT touched: the
  /// script may render the whole app (the usual SPA shape), so a static "this
  /// screen came back empty" card would be a false claim painted into a working
  /// app. Real failures there are caught at runtime by assets/applix-runtime.js,
  /// which reports the actual error instead of guessing.
  /// Fragments without a body are only checked for the hidden-root rule.
  static String ensureVisibleContent(String html) {
    if (html.contains('id="applix-visible-fallback"')) return html;
    final unhidden = html.replaceAllMapped(
        _hiddenRoot, (m) => '${m.group(1)}display: block');
    final body = _bodyBlock.firstMatch(unhidden);
    if (body == null) return unhidden;

    final inner = body.group(1) ?? '';
    final visibleText = inner
        .replaceAll(
            RegExp(r'<(script|style)\b[\s\S]*?</\1\s*>', caseSensitive: false),
            '')
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll(RegExp(r'\s+'), '');
    if (visibleText.isNotEmpty || _controlTag.hasMatch(inner)) return unhidden;
    // Markup is rendered by JavaScript: the runtime guard decides, not this pass.
    if (_scriptTag.hasMatch(inner)) return unhidden;

    const fallback = '<div id="applix-visible-fallback" style="'
        'margin:24px;padding:20px;border-radius:14px;'
        'background:#1A1A2E;color:#FFFFFF;'
        'font:15px/1.5 system-ui,Roboto,sans-serif;text-align:center">'
        '<div style="font-weight:600;font-size:17px;margin-bottom:8px">'
        'This screen came back empty</div>'
        '<div style="opacity:.75;font-size:13px">'
        'Generate the app again, or ask for the main screen to be built.'
        '</div></div>';
    final close = unhidden.toLowerCase().lastIndexOf('</body>');
    if (close == -1) return unhidden;
    return unhidden.substring(0, close) + fallback + unhidden.substring(close);
  }

  /// Keeps generated content from being invisible by default.
  ///
  /// Adds a stylesheet that makes the document fill the screen and forces
  /// `opacity` and `visibility` back to visible on the main containers. It does
  /// not change `display` or colors, so an app's own layout stays intact.
  static String ensureVisibilityGuard(String html) {
    if (html.contains('id="applix-visibility-guard"')) return html;
    const guard = '<style id="applix-visibility-guard">'
        'html,body{min-height:100%;}'
        'body,#app,#root,main,.ax-page{opacity:1;visibility:visible;}'
        '</style>';
    final head =
        RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
    if (head == null) return html; // fragments are left exactly as they are
    return html.substring(0, head.end) + guard + html.substring(head.end);
  }

  static final RegExp _inlineHandlerCall = RegExp(
      r'''\bon[a-z]+\s*=\s*["']\s*([A-Za-z_$][\w$]*)\s*\(''',
      caseSensitive: false);

  /// Makes functions that inline handlers call reachable from `window`.
  ///
  /// For every `onclick="name(...)"`-style call, a guarded `window.name = name`
  /// runs after the document's scripts. A top-level declaration becomes global;
  /// a name that only exists inside a closure is skipped (the guard catches the
  /// ReferenceError), so the document is never broken by this step.
  static String bindInlineHandlers(String html) {
    if (html.contains('id="applix-handler-bind"')) return html;
    final names = _inlineHandlerCall
        .allMatches(html)
        .map((m) => m.group(1)!)
        .where((n) =>
            !const {'this', 'event', 'return', 'if', 'javascript'}.contains(n))
        .toSet();
    if (names.isEmpty) return html;
    final bindings = StringBuffer('<script id="applix-handler-bind">\n');
    for (final name in names) {
      bindings.write('try{window.$name = $name;}catch(e){}\n');
    }
    bindings.write('</script>');
    final close = html.toLowerCase().lastIndexOf('</body>');
    if (close == -1) return '$html\n$bindings';
    return html.substring(0, close) +
        bindings.toString() +
        '\n' +
        html.substring(close);
  }

  /// Sanitizes a document without knowing its project files. Used as a final
  /// pass right before the HTML is served or packaged.
  static String normalizeDocument(String html) =>
      normalize(html, const {}).html;

  static String _glue(String specifier) {
    final safe = specifier.replaceAll('"', '%22');
    return '<script type="module">\n'
        'import * as __applixModule from "$safe";\n'
        'try{\n'
        '  window.__applixModules=window.__applixModules||{};\n'
        '  window.__applixModules["$safe"]=__applixModule;\n'
        '  Object.keys(__applixModule).forEach(function(k){\n'
        '    try{if(!(k in window))window[k]=__applixModule[k];}catch(e){}\n'
        '  });\n'
        '}catch(e){}\n'
        '</script>';
  }

  static String? _srcOf(String attrs) {
    final m = _srcAttr.firstMatch(attrs);
    if (m == null) return null;
    return m.group(1) ?? m.group(2) ?? m.group(3);
  }

  static String? _fileKey(String src, Map<String, String> files) {
    var path = src.trim();
    final lower = path.toLowerCase();
    if (lower.startsWith('http:') ||
        lower.startsWith('https:') ||
        lower.startsWith('data:') ||
        lower.startsWith('blob:') ||
        lower.startsWith('//')) {
      return null;
    }
    final cut = path.indexOf('?');
    if (cut != -1) path = path.substring(0, cut);
    while (path.startsWith('./')) {
      path = path.substring(2);
    }
    while (path.startsWith('/')) {
      path = path.substring(1);
    }
    return files.containsKey(path) ? path : null;
  }

  /// Rewrites the opening tag of a script so it runs as a module.
  static String _asModule(String whole) {
    final close = whole.indexOf('>');
    if (close == -1) return whole;
    final open = whole
        .substring(0, close + 1)
        .replaceAll(_typeAttr, '')
        .replaceFirst(
            RegExp(r'<script', caseSensitive: false), '<script type="module"');
    return open + whole.substring(close + 1);
  }
}

/// The two facts [ScriptSanitizer] needs about a script, computed from one scan.
class _JsScan {
  final bool hasImport;
  final bool hasExport;

  const _JsScan(this.hasImport, this.hasExport);

  factory _JsScan.of(List<JsToken> tokens) {
    var hasImport = false;
    var hasExport = false;
    for (var i = 0; i < tokens.length; i++) {
      if (!hasImport && JsLexer.isStaticImportStatement(tokens, i)) {
        hasImport = true;
      }
      if (!hasExport && JsLexer.isExportKeyword(tokens, i)) {
        hasExport = true;
      }
      if (hasImport && hasExport) break;
    }
    return _JsScan(hasImport, hasExport);
  }
}

/// One literal replacement of `[start, end)` in the source.
class _Edit {
  final int start;
  final int end;
  final String replacement;

  const _Edit(this.start, this.end, this.replacement);
}
