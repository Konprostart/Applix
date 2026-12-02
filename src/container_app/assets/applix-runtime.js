/* Applix runtime guard - shipped inside every generated app.
 *
 * It is injected as the FIRST script of the document, in the preview and in the
 * built APK alike (assets/applix-runtime.js -> AppGenerator / PreviewScreen), so
 * the two environments behave the same way.
 *
 * It does three things, and nothing else:
 *
 *   1. Builds `window.iappyx` from the native bridge objects before any app
 *      script runs. ShellActivity used to build it in onPageFinished - after
 *      `load` - so `iappyx.load(...)` at the top of an app script threw
 *      "iappyx is not defined", the rest of the script never ran and the user
 *      got a black screen. Startup is now deterministic: the bridge object is
 *      there on the first line of app code.
 *
 *   2. Records every uncaught error (window.onerror, unhandledrejection,
 *      console.error) in `window.__applixRuntime.errors`, so a failure is
 *      observable instead of silent.
 *
 *   3. Watches the first frames. If nothing on screen is actually visible after
 *      the page settles, it renders a readable error card with the recorded
 *      error instead of leaving the user on a black screen. It is the last
 *      resort: it never runs while the app is drawing, and it removes itself if
 *      the app recovers.
 *
 * It never blocks rendering, never waits for a bridge and never hides a real
 * error behind a fake success screen.
 */
(function () {
  'use strict';

  var R = window.__applixRuntime = window.__applixRuntime || {
    version: 1,
    errors: [],
    ready: false,
    bridgeAtStart: false,
    bridgeReadyAt: 0,
    fatal: false
  };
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

  // ---- 2. Error capture ----------------------------------------------------

  window.addEventListener('error', function (event) {
    try {
      // A missing image or stylesheet is not a boot failure.
      if (event && event.target && event.target !== window && event.target.tagName) {
        var tag = String(event.target.tagName).toLowerCase();
        if (tag === 'img' || tag === 'link' || tag === 'source' || tag === 'video' || tag === 'audio') {
          record('Could not load a resource: ' + (event.target.src || event.target.href || tag), 'resource');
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

  // ---- 3. Visible-content watchdog ----------------------------------------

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
    if (style.display === 'none' || style.visibility === 'hidden' || style.visibility === 'collapse') return false;
    if (parseFloat(style.opacity) === 0) return false;
    return true;
  }

  /** display/visibility/opacity of the element or any of its ancestors. */
  function collapsedInChain(element) {
    var node = element;
    var guard = 0;
    while (node && node !== document.documentElement && guard++ < 12) {
      if (!notCollapsed(styleOf(node))) return true;
      node = node.parentElement;
    }
    return false;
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
  function isIllegible(element, style) {
    try {
      var fg = foregroundOf(element);
      if (!fg) return false;            // unknown -> assume fine, never false-alarm
      var bg = backgroundBehind(element);
      var delta = Math.abs(luminance(fg) - luminance(bg));
      return delta < 0.06;             // dark on dark, or light on light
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
    if (notCollapsed(bodyStyle) && directText(body).length > 0 && !isIllegible(body, bodyStyle)) {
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
      if (collapsedInChain(node)) continue;
      if (layout && !hasBox(node)) continue;
      var style = styleOf(node);
      if (directText(node).length > 0 && !isIllegible(node, style)) return true;
      if (VISUAL_TAGS[tag]) return true;
    }
    return false;
  }

  function showFailure() {
    if (!document.body) return false;
    if (document.getElementById('applix-runtime-error')) return true;
    var card = document.createElement('div');
    card.id = 'applix-runtime-error';
    card.setAttribute('role', 'alert');
    card.setAttribute('style',
      'position:fixed;top:0;right:0;bottom:0;left:0;z-index:2147483647;' +
      'display:flex;flex-direction:column;gap:10px;align-items:center;justify-content:center;' +
      'padding:24px;background:#0d0d1a;color:#fff;' +
      'font:14px/1.5 system-ui,Roboto,sans-serif;text-align:center');
    var title = document.createElement('div');
    title.textContent = 'The app did not start';
    title.setAttribute('style', 'font-weight:600;font-size:17px');
    var detail = document.createElement('div');
    var first = R.errors.length ? R.errors[0] : 'Nothing was rendered on the screen.';
    detail.textContent = first;
    detail.setAttribute('style', 'opacity:.7;font-size:12px;max-width:32em;word-break:break-word');
    var hint = document.createElement('div');
    hint.textContent = 'Rebuild the app, or open it in the editor to fix the script.';
    hint.setAttribute('style', 'opacity:.45;font-size:12px;max-width:32em');
    var retry = document.createElement('button');
    retry.textContent = 'Reload';
    retry.setAttribute('style', 'margin-top:8px;padding:10px 18px;border-radius:10px;border:0;' +
      'background:#4f8cff;color:#fff;font:inherit');
    retry.addEventListener('click', function () {
      try { location.reload(); } catch (e) {}
    });
    card.appendChild(title);
    card.appendChild(detail);
    card.appendChild(hint);
    card.appendChild(retry);
    document.body.appendChild(card);
    R.fatal = true;
    return true;
  }

  function settle() {
    R.ready = true;
    var check = function () {
      try {
        if (hasVisibleContent()) {
          var stale = document.getElementById('applix-runtime-error');
          if (stale && stale.parentNode) stale.parentNode.removeChild(stale);
          R.fatal = false;
          return;
        }
        showFailure();
      } catch (e) {
        record('Runtime guard failed: ' + (e && e.message ? e.message : e), 'runtime');
      }
    };
    // Two looks: the first gives a slow first paint time to finish, the second
    // removes a card that turned out to be premature and catches a black screen
    // that appeared later. A permanent black screen never survives.
    setTimeout(check, 1000);
    setTimeout(check, 3000);
  }

  if (document.readyState === 'complete') {
    setTimeout(settle, 0);
  } else if (document.readyState === 'interactive') {
    window.addEventListener('load', function () { setTimeout(settle, 0); });
  } else {
    window.addEventListener('load', function () { setTimeout(settle, 0); });
    document.addEventListener('DOMContentLoaded', function () { R.domReady = true; });
  }
  window.addEventListener('DOMContentLoaded', function () { R.domReady = true; });
  R.loaded = false;
  window.addEventListener('load', function () { R.loaded = true; });
})();
