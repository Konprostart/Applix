/// Pure document transforms for the Applix UI Kit.
///
/// Kept free of Flutter imports so the packager, the preview and the test
/// harness all run the exact same code: [UiKit] adds asset loading on top,
/// `tools/e2e/normalize.dart` runs this file directly with a plain Dart SDK.
library;

import 'dart:convert';

class UiKitDocument {
  /// id of the injected stylesheet (also guards against double injection).
  static const styleId = 'applix-ui-kit';

  /// Names of the kit files shipped next to index.html in every built app.
  static const cssFileName = 'applix-ui.css';
  static const jsFileName = 'applix-ui.js';

  /// Version advertised in app.json (`uiKit.version`).
  static const version = 2;

  /// True when the app explicitly opted out of the UI kit.
  static bool isOptedOut(String html) {
    final lower = html.toLowerCase();
    if (!lower.contains('applix-ui')) return false;
    return lower.contains('content="off"') || lower.contains("content='off'");
  }

  /// True when the app asked for an edge-to-edge (immersive) layout.
  static bool wantsEdgeToEdge(String html) {
    final lower = html.toLowerCase();
    if (!lower.contains('applix-edge-to-edge')) return false;
    return lower.contains('content="true"') || lower.contains("content='true'");
  }

  /// Pure injection: inserts the stylesheet right after the opening `<head>`.
  static String applyTo(String html, String css) {
    if (isOptedOut(html)) return html;
    if (css.isEmpty) return html;
    if (html.contains('id="$styleId"')) return html;
    final block = '<style id="$styleId">\n$css\n</style>';
    final open = openHeadEnd(html);
    if (open != -1) return html.substring(0, open) + '\n$block' + html.substring(open);
    if (html.contains('<html>')) {
      return html.replaceFirst('<html>', '<html>\n<head>\n$block\n</head>');
    }
    return '$block\n$html';
  }

  /// Index just past the `>` of the document's real `<head ...>` tag.
  ///
  /// Returns -1 when the document has no head. The end of `<head>` is found
  /// from the head tag itself - `html.indexOf('>')` would land on the end of
  /// the `<!DOCTYPE ...>` declaration for a `<head lang="en">` document and
  /// put the injected block in front of `<html>`.
  static int openHeadEnd(String html) {
    final match = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
    return match == null ? -1 : match.end;
  }

  /// Per-app theme written next to index.html in the built APK.
  /// The shell reads it and applies the status/navigation bar colors.
  static String buildAppTheme({
    int? accentColor,
    bool edgeToEdge = false,
  }) {
    final accent = accentColor ?? 0xFF4FC3F7;
    final hex = '#${(accent & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    // Light icons on the system bars unless the accent is very light.
    final r = (accent >> 16) & 0xFF;
    final g = (accent >> 8) & 0xFF;
    final b = accent & 0xFF;
    final luminance = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
    final lightIcons = luminance < 0.55;
    return jsonEncode({
      'statusBar': hex,
      'statusBarLight': lightIcons,
      'navBar': hex,
      'navBarLight': lightIcons,
      'edgeToEdge': edgeToEdge,
    });
  }
}
