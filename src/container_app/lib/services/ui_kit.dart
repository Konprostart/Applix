/// Applix UI Kit - injects the built-in design system into generated apps.
///
/// The stylesheet is added as the FIRST <style> block, so an app's own CSS
/// always wins. Apps can opt out with:
///   <meta name="applix-ui" content="off">
///
/// The string transforms live in [UiKitDocument], which has no Flutter
/// dependency, so the packager, the preview and the test harness run exactly
/// the same code (see tools/e2e/normalize.dart).
library;

import 'package:flutter/services.dart' show rootBundle;

import 'ui_kit_document.dart';

export 'ui_kit_document.dart' show UiKitDocument;

class UiKit {
  static const assetPath = 'assets/applix-ui.css';
  static const jsAssetPath = 'assets/applix-ui.js';

  /// The runtime guard that runs before every app script (bridge namespace,
  /// error capture, black-screen watchdog). Injected by the preview and by the
  /// packager, so both environments behave identically.
  static const runtimeAssetPath = 'assets/applix-runtime.js';

  static const styleId = UiKitDocument.styleId;
  static const cssFileName = UiKitDocument.cssFileName;
  static const jsFileName = UiKitDocument.jsFileName;
  static const version = UiKitDocument.version;

  static String? _css;
  static String? _js;
  static String? _runtime;

  /// The design system CSS (cached after the first read).
  static Future<String> loadCss() async {
    if (_css != null) return _css!;
    try {
      _css = await rootBundle.loadString(assetPath);
    } catch (_) {
      _css = '';
    }
    return _css!;
  }

  /// The companion UI kit script (cached after the first read).
  static Future<String> loadJs() async {
    if (_js != null) return _js!;
    try {
      _js = await rootBundle.loadString(jsAssetPath);
    } catch (_) {
      _js = '';
    }
    return _js!;
  }

  /// The runtime guard source (cached after the first read).
  static Future<String> loadRuntime() async {
    if (_runtime != null) return _runtime!;
    try {
      _runtime = await rootBundle.loadString(runtimeAssetPath);
    } catch (_) {
      _runtime = '';
    }
    return _runtime!;
  }

  static bool isOptedOut(String html) => UiKitDocument.isOptedOut(html);

  static bool wantsEdgeToEdge(String html) => UiKitDocument.wantsEdgeToEdge(html);

  /// Inject the design system into an HTML document.
  static Future<String> applyTo(String html) async {
    final css = await loadCss();
    return UiKitDocument.applyTo(html, css);
  }

  /// Pure variant of [applyTo] - inserts the stylesheet after <head>.
  static String inject(String html, String css) => UiKitDocument.applyTo(html, css);

  /// Per-app theme written next to index.html in the built APK.
  static String buildAppTheme({
    int? accentColor,
    bool edgeToEdge = false,
  }) =>
      UiKitDocument.buildAppTheme(accentColor: accentColor, edgeToEdge: edgeToEdge);
}
