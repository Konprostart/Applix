/* Applix runtime guard - shipped inside every generated app.
 *
 * It is injected as the FIRST script of the document, in the preview and in the
 * built APK alike (assets/applix-runtime.js -> AppGenerator / PreviewScreen), so
 * the two environments behave the same way.
 *
 * It does five things, and nothing else:
 *
 *   1. Builds `window.iappyx` from the native bridge objects before any app
 *      script runs. ShellActivity used to build it in onPageFinished - after
 *      `load` - so `iappyx.load(...)` at the top of an app script threw
 *      "iappyx is not defined", the rest of the script never ran and the user
 *      got a black screen. Startup is now deterministic: the bridge object is
 *      there on the first line of app code.
 *
 *   2. Makes Web storage safe to touch. `localStorage`, `sessionStorage` and
 *      `indexedDB` throw a SecurityError on an opaque origin (file://) and when
 *      storage is disabled. A model that writes `localStorage.getItem(...)` at
 *      the top of its script would therefore die before the first paint. The
 *      guard installs a working stand-in backed by the native storage bridge,
 *      so the call always succeeds.
 *
 *   3. Records every uncaught error, failed script/asset load and rejected
 *      promise in `window.__applixRuntime.errors`, together with the document
 *      URL, so a failure is observable and diagnosable instead of silent.
 *
 *   4. Rescues an invisible screen. A very common generated layout starts at
 *      `opacity:0` / `visibility:hidden` / `display:none` and is revealed by
 *      script; when that script fails, the app is a black screen. The guard
 *      clears that invisibility (the app's own content then paints) before it
 *      gives up.
 *
 *   5. Watches the first frames. If nothing on screen is visible after the page
 *      settles - and stays invisible - it renders a readable error card with the
 *      recorded error instead of leaving the user on a black screen. The card is
 *      attached to <html>, not <body>, and every property is !important, so an
 *      invisible <body> can never hide the diagnostic as well. It removes itself
 *      the moment the app becomes visible, including long after `load`.
 *
 * It never blocks rendering, never waits for a bridge and never hides a real
 * error behind a fake success screen.
 */
(function () {
  'use strict';

  var R = window.__applixRuntime = window.__applixRuntime || {
    version: 2,
    errors: [],
    ready: false,
    bridgeAtStart: false,
    bridgeReadyAt: 0,
    fatal: false
  };
  R.version = 2;
  R.url = String(window.location && window.location.href || '');
  R.origin = String(window.location && window.location.origin || 'null');
  var MAX_ERRORS = 8;

  function record(message, source) {
    try {
      var text = String(message === null || message === undefined ? 'Unknown error' : message);
      if (source) text += ' (' + String(source) + ')';
      if (text.length > 400) text = text.substring(0, 400) + '\u2026';
      for (var i = 0; i < R.errors.length; i++) {
        if (R.errors[i] === text) return;
      }
      if (R.errors.length < MAX_ERRORS) R.errors.push(text);
      try { console.error('[Applix] ' + text); } catch (e) {}
    } catch (e) {}
  }
  R.record = record;

  // ---- 1. The bridge namespace, before every app script --------------------

  var NAMESPACES = [
    ['storage', 'iappyxStorage'], ['device', 'iappyxDevice'], ['camera', 'iappyxCamera'],
    ['location', 'iappyxLocation'], ['notification', 'iappyxNotification'],
    ['vibration', 'iappyxVibration'], ['clipboard', 'iappyxClipboard'],
    ['sensor', 'iappyxSensor'], ['tts', 'iappyxTts'], ['alarm', 'iappyxAlarm'],
    ['audio', 'iappyxAudio'], ['screen', 'iappyxScreen'], ['contacts', 'iappyxContacts'],
    ['sms', 'iappyxSms'], ['calendar', 'iappyxCalendar'], ['biometric', 'iappyxBiometric'],
    ['nfc', 'iappyxNfc'], ['sqlite', 'iappyxSqlite'], ['secure', 'iappyxVault'],
    ['download', 'iappyxDownload'], ['media', 'iappyxMedia'],
    ['httpServer', 'iappyxHttpServer'], ['httpClient', 'iappyxHttpClient'],
    ['ssh', 'iappyxSsh'], ['smb', 'iappyxSmb'], ['ble', 'iappyxBle'], ['push', 'iappyxPush'],
    ['tcp', 'iappyxTcp'], ['nsd', 'iappyxNsd'], ['udp', 'iappyxUdp'],
    ['wifiDirect', 'iappyxWifiDirect'], ['bluetooth', 'iappyxBluetooth'],
    ['tasks', 'iappyxTasks'], ['widget', 'iappyxWidget'], ['trigger', 'iappyxTrigger'],
    ['intent', 'iappyxIntent'], ['ui', 'iappyxUi']
  ];

  function buildBridge() {
    if (window.iappyx) return true;
    // Nothing to build on (no native bridge in this context): leave whatever
    // the environment provides and try again on the next tick.
    if (!window.iappyxStorage && !window.iappyxDevice) return false;

    var api = {};
    for (var i = 0; i < NAMESPACES.length; i++) {
      var name = NAMESPACES[i][0];
      var native = window[NAMESPACES[i][1]];
      if (native) api[name] = native;
    }
    api.save = function (key, value) {
      if (window.iappyxStorage) window.iappyxStorage.save(key, value);
    };
    api.load = function (key) {
      return window.iappyxStorage ? window.iappyxStorage.load(key) : null;
    };
    api.remove = function (key) {
      if (window.iappyxStorage) window.iappyxStorage.remove(key);
    };
    api.getPackageName = function () {
      return window.iappyxDevice ? window.iappyxDevice.getPackageName() : '';
    };
    api.getAppName = function () {
      return window.iappyxDevice ? window.iappyxDevice.getAppName() : '';
    };
    api.sharePhoto = function (base64) {
      if (window.iappyxCamera) window.iappyxCamera.sharePhoto(base64);
    };
    api.shareText = function (text, subject) {
      if (window.iappyxCamera) window.iappyxCamera.shareText(text, subject || '');
    };
    api.capabilities = function () {
      try {
        return window.iappyxCapabilities ? JSON.parse(window.iappyxCapabilities.get()) : {};
      } catch (e) {
        return {};
      }
    };
    api.onTextSelected = function (fn) {
      document.addEventListener('selectionchange', function () {
        try {
          var selection = window.getSelection();
          if (selection && selection.toString().trim().length > 0) {
            fn({ text: selection.toString().trim() });
          }
        } catch (e) {}
      });
    };

    window.iappyx = api;
    window.applix = api;
    if (!R.bridgeReadyAt) {
      R.bridgeReadyAt = Date.now();
      R.bridgeAtStart = !R.loaded;
    }
    return true;
  }

  if (!buildBridge()) {
    // The namespace is rebuilt the moment the bridge appears, and again on
    // DOMContentLoaded / load; an app that waits for it keeps working.
    var attempts = 0;
    (function retry() {
      if (buildBridge() || attempts++ > 40) return;
      try { setTimeout(retry, 25); } catch (e) {}
    })();
  }

  // ---- 2. Web storage that never throws ------------------------------------

  /**
   * Returns a Storage-compatible object for [name]. The real one is used when
   * it works; otherwise a stand-in backed by the native storage bridge (which
   * survives restarts) takes its place, so app code keeps working instead of
   * dying on a SecurityError before the first paint.
   */
  function installStorage(name) {
    var real = null;
    try {
      real = window[name];
      if (real && typeof real.getItem === 'function') {
        // Touching the object is what throws on an opaque origin.
        real.getItem('__applix_probe__');
        return;
      }
    } catch (e) {
      record('Web storage "' + name + '" is not available on this origin (' +
        (e && e.message ? e.message : e) + '); using the native storage bridge.', 'storage');
    }

    var prefix = '__ax_' + name + '__';
    var memory = Object.create(null);
    var shim = {
      getItem: function (key) {
        key = String(key);
        try {
          if (window.iappyxStorage) {
            var stored = window.iappyxStorage.load(prefix + key);
            return stored === null || stored === undefined ? null : String(stored);
          }
        } catch (e) {}
        return key in memory ? memory[key] : null;
      },
      setItem: function (key, value) {
        key = String(key);
        var text = String(value);
        memory[key] = text;
        try {
          if (window.iappyxStorage) window.iappyxStorage.save(prefix + key, text);
        } catch (e) {}
      },
      removeItem: function (key) {
        key = String(key);
        delete memory[key];
        try {
          if (window.iappyxStorage) window.iappyxStorage.remove(prefix + key);
        } catch (e) {}
      },
      clear: function () {
        memory = Object.create(null);
      },
      key: function (index) {
        var keys = Object.keys(memory);
        return index >= 0 && index < keys.length ? keys[index] : null;
      }
    };
    Object.defineProperty(shim, 'length', {
      get: function () { return Object.keys(memory).length; }
    });
    try {
      Object.defineProperty(window, name, {
        configurable: true,
        enumerable: true,
        writable: true,
        value: shim
      });
    } catch (e) {
      try { window[name] = shim; } catch (e2) {}
    }
  }

  installStorage('localStorage');
  installStorage('sessionStorage');
  R.storageReady = true;

  // ---- 2b. Overlay helpers an app may call before the UI kit loads ----------
  //
  // closeAllSheets() is part of the UI kit's documented global API. An app that
  // never loads applix-ui.js - or that builds its own sheet markup - still calls
  // it, and an undefined function throws inside a click handler, so the overlay
  // never closes and the app looks frozen. This installs a real implementation
  // (close every visible overlay, newest first) rather than a no-op stub, and it
  // steps aside when the kit's richer version loads later, because the kit
  // assigns over this global.
  //
  // It is deliberately narrow: only the documented overlay API is backfilled.
  // Every other call to a function that does not exist still throws and is
  // reported - that is what keeps real bugs visible.
  function installOverlayCompat() {
    var SEL = '.ax-sheet-backdrop, [data-ax-overlay]';

    function overlayVisible(node) {
      try {
        var style = window.getComputedStyle ? window.getComputedStyle(node) : null;
        if (!style) return true;
        return style.display !== 'none' && style.visibility !== 'hidden' && style.opacity !== '0';
      } catch (e) {
        return true;
      }
    }

    if (typeof window.closeAllSheets !== 'function') {
      window.closeAllSheets = function closeAllSheets() {
        var nodes = document.querySelectorAll(SEL);
        var closed = 0;
        for (var i = nodes.length - 1; i >= 0; i--) {
          var node = nodes[i];
          // Hidden nodes are reusable sheet markup, not open overlays: leave
          // them attached so the app can show them again.
          if (!overlayVisible(node)) continue;
          if (node.classList) {
            node.classList.remove('ax-sheet-backdrop--show');
            node.classList.remove('ax-sheet-backdrop--open');
          }
          // Clear an inline display (hand-rolled sheet), but do not touch a node
          // that is hidden by a class - clearing it would fight the reopen.
          if (node.style && node.style.display && node.style.display !== 'none') {
            node.style.display = 'none';
          }
          closed++;
        }
        try { document.body.style.overflow = ''; } catch (e) {}
        if (closed) {
          try {
            console.info('[Applix] closeAllSheets() from the runtime fallback (UI kit not loaded), ' +
              closed + ' overlay(s) closed');
          } catch (e) {}
        }
        return closed;
      };
    }

    if (typeof window.hasOpenSheet !== 'function') {
      window.hasOpenSheet = function hasOpenSheet() {
        var nodes = document.querySelectorAll(SEL);
        for (var i = 0; i < nodes.length; i++) {
          var node = nodes[i];
          if (node.classList && node.classList.contains('ax-sheet-backdrop--js')) {
            if (node.classList.contains('ax-sheet-backdrop--show')) return true;
            continue;
          }
          if (overlayVisible(node)) return true;
        }
        return false;
      };
    }
  }
  installOverlayCompat();

  // ---- 3. Error capture ----------------------------------------------------

  var RESOURCE_TAGS = {
    img: 1, link: 1, source: 1, video: 1, audio: 1, script: 1, iframe: 1, embed: 1, object: 1
  };

  window.addEventListener('error', function (event) {
    try {
      // A failed script or asset load arrives as an event whose target is the
      // element, not the window. It must name the URL: "Script error" with no
      // source is not a diagnosable failure.
      if (event && event.target && event.target !== window && event.target.tagName) {
        var tag = String(event.target.tagName).toLowerCase();
        if (RESOURCE_TAGS[tag]) {
          var url = event.target.src || event.target.href || event.target.data || '';
          var short = url ? String(url).split('/').pop() : tag;
          record('Could not load ' + tag + ': ' + short, url);
          R.resourceErrors = (R.resourceErrors || 0) + 1;
          return;
        }
      }
      var where = event && event.lineno ? ' @' + event.lineno + ':' + (event.colno || 0) : '';
      record((event && event.message ? event.message : 'Script error') + where,
        event && event.filename ? String(event.filename).split('/').pop() : '');
    } catch (e) {}
  }, true);

  window.addEventListener('unhandledrejection', function (event) {
    try {
      var reason = event && event.reason;
      record('Unhandled promise rejection: ' +
        (reason && reason.message ? reason.message : reason || 'unknown'));
    } catch (e) {}
  });

  // ---- 4./5. Visibility rescue and watchdog --------------------------------

  function styleOf(element) {
    try { return window.getComputedStyle(element); } catch (e) { return null; }
  }

  /** Does the element paint a box on screen? */
  function hasBox(element) {
    try {
      var rect = element.getBoundingClientRect();
      return rect.width > 2 && rect.height > 2;
    } catch (e) {
      return false;
    }
  }

  /** display / visibility / opacity say the element can be seen. */
  function notCollapsed(style) {
    if (!style) return false;
    if (style.display === 'none' || style.visibility === 'hidden' ||
        style.visibility === 'collapse') return false;
    if (parseFloat(style.opacity) === 0) return false;
    return true;
  }

  /** The first element in the body -> <html> chain that is hidden. */
  function hiddenAncestor(element) {
    var node = element;
    var guard = 0;
    while (node && node !== document.documentElement && guard++ < 12) {
      if (!notCollapsed(styleOf(node))) return node;
      node = node.parentElement;
    }
    return null;
  }

  function parseColor(value) {
    if (!value) return null;
    var m = String(value).match(/rgba?\(([^)]+)\)/);
    if (!m) return null;
    var parts = m[1].split(',').map(function (p) { return parseFloat(p); });
    if (parts.length < 3) return null;
    var alpha = parts.length > 3 ? parts[3] : 1;
    return { r: parts[0] / 255, g: parts[1] / 255, b: parts[2] / 255, a: isNaN(alpha) ? 1 : alpha };
  }

  function luminance(color) {
    var channel = function (c) {
      return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b);
  }

  /** The first painted background behind [element]. */
  function backgroundBehind(element) {
    var node = element;
    var guard = 0;
    while (node && guard++ < 12) {
      var style = styleOf(node);
      if (style) {
        var color = parseColor(style.backgroundColor);
        if (color && color.a > 0.05) return color;
      }
      node = node.parentElement;
    }
    return { r: 1, g: 1, b: 1, a: 1 };
  }

  /** The first declared text color at or above [element]. */
  function foregroundOf(element) {
    var node = element;
    var guard = 0;
    while (node && guard++ < 12) {
      var style = styleOf(node);
      if (style) {
        var color = parseColor(style.color);
        if (color) return color;
      }
      node = node.parentElement;
    }
    return null;
  }

  /** True when text exists but cannot be read on its background. */
  function isIllegible(element) {
    try {
      var fg = foregroundOf(element);
      if (!fg) return false;            // unknown -> assume fine, never false-alarm
      var bg = backgroundBehind(element);
      return Math.abs(luminance(fg) - luminance(bg)) < 0.06; // dark on dark, light on light
    } catch (e) {
      return false;
    }
  }

  function directText(element) {
    var text = '';
    for (var i = 0; i < element.childNodes.length; i++) {
      var node = element.childNodes[i];
      if (node.nodeType === 3) text += node.nodeValue;
    }
    return text.replace(/\s+/g, ' ').trim();
  }

  var VISUAL_TAGS = {
    img: 1, canvas: 1, svg: 1, video: 1, table: 1, input: 1, button: 1,
    select: 1, textarea: 1, progress: 1, hr: 1, iframe: 1
  };

  /** True when the user can actually see and read something. */
  function hasVisibleContent() {
    var body = document.body;
    if (!body) return false;

    // Text placed directly in <body> (no wrapper element).
    var bodyStyle = styleOf(body);
    if (notCollapsed(bodyStyle) && directText(body).length > 0 && !isIllegible(body)) {
      return true;
    }

    var layout = false;
    try {
      var rect = body.getBoundingClientRect();
      layout = rect.width > 2 && rect.height > 2;
    } catch (e) {}

    var nodes = body.getElementsByTagName('*');
    var limit = Math.min(nodes.length, 2000);
    for (var i = 0; i < limit; i++) {
      var node = nodes[i];
      if (!node) continue;
      if (node.id === 'applix-runtime-error') continue;
      var tag = node.tagName ? node.tagName.toLowerCase() : '';
      if (tag === 'script' || tag === 'style' || tag === 'template' ||
          tag === 'link' || tag === 'head' || tag === 'meta' || tag === 'title') continue;
      if (hiddenAncestor(node)) continue;
      if (layout && !hasBox(node)) continue;
      if (directText(node).length > 0 && !isIllegible(node)) return true;
      if (VISUAL_TAGS[tag] && (!layout || hasBox(node))) return true;
    }
    return false;
  }

  /** Clears opacity/visibility/display on one element. Returns true if changed. */
  function unhide(node) {
    var style = styleOf(node);
    if (!style || !node.style) return false;
    var changed = false;
    try {
      if (parseFloat(style.opacity) === 0) {
        node.style.setProperty('opacity', '1', 'important');
        changed = true;
      }
      if (style.visibility === 'hidden' || style.visibility === 'collapse') {
        node.style.setProperty('visibility', 'visible', 'important');
        changed = true;
      }
      if (style.display === 'none') {
        node.style.setProperty('display', 'block', 'important');
        changed = true;
      }
    } catch (e) {}
    return changed;
  }

  /** True when the hidden element holds text or controls that would then show. */
  function holdsContent(element) {
    try {
      if (directText(element).length > 0) return true;
      var nodes = element.getElementsByTagName('*');
      var limit = Math.min(nodes.length, 400);
      for (var i = 0; i < limit; i++) {
        var tag = nodes[i].tagName ? nodes[i].tagName.toLowerCase() : '';
        if (VISUAL_TAGS[tag]) return true;
        if (directText(nodes[i]).length > 0) return true;
      }
    } catch (e) {}
    return false;
  }

  /**
   * Removes the invisibility that hides the app's own content.
   *
   * A generated layout that starts at opacity:0 and is revealed by script stays
   * invisible forever when that script fails. Clearing it is safe: it can only
   * ever reveal content the app already built. Two shapes are handled - the
   * body/<html> chain, and the app's own root container (`#app`, `#root`,
   * `main`, `.ax-page`), which is the most common one in generated markup.
   * Returns true when something was changed.
   */
  function rescueVisibility() {
    var body = document.body;
    if (!body) return false;
    var changed = false;
    var node = body;
    var guard = 0;
    while (node && guard++ < 6) {
      if (unhide(node)) changed = true;
      if (node === document.documentElement) break;
      node = node.parentElement;
    }
    // The app's root container, but only when un-hiding it would actually put
    // something on screen. A deliberate `display:none` screen that is not the
    // one on show is left alone.
    try {
      var roots = document.querySelectorAll('#app,#root,main,.ax-page');
      for (var i = 0; i < roots.length && i < 8; i++) {
        var root = roots[i];
        if (!notCollapsed(styleOf(root)) && holdsContent(root) && unhide(root)) {
          changed = true;
        }
      }
    } catch (e) {}
    if (changed) {
      record('The screen was hidden by CSS (opacity/visibility/display) and has ' +
        'been made visible so the app can be seen.', 'visibility');
    }
    return changed;
  }

  function showFailure() {
    var root = document.documentElement || document.body;
    if (!root) return false;
    if (document.getElementById('applix-runtime-error')) return true;
    var card = document.createElement('div');
    card.id = 'applix-runtime-error';
    card.setAttribute('role', 'alert');
    // Attached to <html>, every property !important: an invisible <body> must
    // not be able to hide the diagnostic too.
    card.setAttribute('style',
      'position:fixed !important;top:0 !important;right:0 !important;' +
      'bottom:0 !important;left:0 !important;z-index:2147483647 !important;' +
      'display:flex !important;flex-direction:column !important;gap:10px !important;' +
      'align-items:center !important;justify-content:center !important;' +
      'padding:24px !important;margin:0 !important;' +
      'background:#0d0d1a !important;color:#fff !important;' +
      'opacity:1 !important;visibility:visible !important;' +
      'transform:none !important;filter:none !important;' +
      'font:14px/1.5 system-ui,Roboto,sans-serif !important;text-align:center !important');
    var title = document.createElement('div');
    title.textContent = 'The app did not start';
    title.setAttribute('style', 'font-weight:600 !important;font-size:17px !important;color:#fff !important');
    var detail = document.createElement('div');
    var first = R.errors.length ? R.errors[0] : 'Nothing was rendered on the screen.';
    detail.textContent = first;
    detail.setAttribute('style',
      'opacity:.7 !important;font-size:12px !important;max-width:32em !important;' +
      'word-break:break-word !important;color:#fff !important');
    var hint = document.createElement('div');
    hint.textContent = 'Rebuild the app, or open it in the editor to fix the script.';
    hint.setAttribute('style',
      'opacity:.45 !important;font-size:12px !important;max-width:32em !important;color:#fff !important');
    var retry = document.createElement('button');
    retry.textContent = 'Reload';
    retry.setAttribute('style',
      'margin-top:8px !important;padding:10px 18px !important;border-radius:10px !important;' +
      'border:0 !important;background:#4f8cff !important;color:#fff !important;font:inherit !important');
    retry.addEventListener('click', function () {
      try { location.reload(); } catch (e) {}
    });
    card.appendChild(title);
    card.appendChild(detail);
    card.appendChild(hint);
    card.appendChild(retry);
    root.appendChild(card);
    R.fatal = true;
    return true;
  }

  function removeFailure() {
    var stale = document.getElementById('applix-runtime-error');
    if (stale && stale.parentNode) {
      stale.parentNode.removeChild(stale);
      R.fatal = false;
      return true;
    }
    return false;
  }

  /** Removes the card as soon as the app really draws something. */
  function checkVisible() {
    if (hasVisibleContent()) {
      removeFailure();
      return true;
    }
    return false;
  }

  var settled = false;
  var finished = false;
  var polls = 0;

  /**
   * Keeps looking. Two rounds were not enough: an app that paints after the
   * third second used to keep the failure card on top of a working screen
   * forever, and an app that hid itself later used to keep a black screen.
   * A slow start is normal; a permanent black screen is not.
   */
  function poll() {
    if (finished) return;
    polls++;
    if (checkVisible()) {
      // Something is on screen. Keep one cheap guard against a late hide for a
      // few more rounds, then stop touching the DOM entirely.
      if (polls > 8) { finished = true; return; }
      try { setTimeout(poll, 1000); } catch (e) {}
      return;
    }
    // Nothing is visible. Clear the CSS that hides the app's own markup first:
    // that is a far better outcome than a diagnostic card.
    var rescued = rescueVisibility();
    if (rescued && checkVisible()) {
      try { setTimeout(poll, 1000); } catch (e) {}
      return;
    }
    showFailure();
    if (polls < 20) {
      try { setTimeout(poll, 1000); } catch (e) {}
    }
  }

  function settle() {
    if (settled) return;
    settled = true;
    R.ready = true;
    // 400ms lets a synchronous first paint finish; then every second for 20s.
    try { setTimeout(poll, 400); } catch (e) { poll(); }
  }

  if (document.readyState === 'complete') {
    setTimeout(settle, 0);
  } else {
    window.addEventListener('load', function () { setTimeout(settle, 0); });
    document.addEventListener('DOMContentLoaded', function () { R.domReady = true; });
  }
  window.addEventListener('domcontentloaded', function () { R.domReady = true; });
  R.loaded = false;
  window.addEventListener('load', function () { R.loaded = true; });

  // A DOM change is the strongest signal that the app started drawing; react to
  // it immediately instead of waiting for the next poll.
  try {
    if (window.MutationObserver && document.documentElement) {
      var observer = new window.MutationObserver(function () {
        if (finished) return;
        if (checkVisible() && polls > 1) {
          // Keep polling a little so a later hide is still caught.
        }
      });
      observer.observe(document.documentElement, {
        childList: true, subtree: true, attributes: true
      });
    }
  } catch (e) {}

  R.check = checkVisible;
})();
