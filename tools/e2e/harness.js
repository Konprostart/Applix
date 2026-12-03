#!/usr/bin/env node
/*
 * Applix runtime harness.
 *
 * Runs a *already prepared* app document (the exact bytes the shell serves)
 * inside jsdom, in one of two execution models:
 *
 *   apk      - what the installed APK really does today: the native
 *              addJavascriptInterface objects (iappyxStorage, iappyxDevice, ...)
 *              exist from the first script, but the `window.iappyx` namespace
 *              object is only built by ShellActivity.onPageFinished, i.e. AFTER
 *              the `load` event.
 *   preview  - what PreviewScreen really does: its bridge shim defines
 *              `window.iappyx` in <head>, before any app script.
 *
 * It then reports whether the app rendered, whether the first frame is visible,
 * and every uncaught error. That is how the preview/APK divergence is measured
 * without an emulator.
 *
 * Usage:
 *   node harness.js --mode apk --doc out/index.html [--root out] [--json]
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { JSDOM, VirtualConsole, ResourceLoader } = require('jsdom');

const ORIGIN = 'https://appassets.androidplatform.net/assets/app/';

function parseArgs(argv) {
  const out = { mode: 'apk', json: false, settle: 1600 };
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--mode') out.mode = argv[++i];
    else if (a === '--doc') out.doc = argv[++i];
    else if (a === '--root') out.root = argv[++i];
    else if (a === '--settle') out.settle = Number(argv[++i]);
    else if (a === '--interact') out.interact = true;
    else if (a === '--json') out.json = true;
    else throw new Error('unknown argument: ' + a);
  }
  if (!out.doc) throw new Error('--doc is required');
  if (!['apk', 'preview'].includes(out.mode)) throw new Error('--mode must be apk or preview');
  out.root = out.root || path.dirname(out.doc);
  return out;
}

/** Files of the app root, keyed by the path the document references. */
function readTree(root) {
  const files = new Map();
  (function walk(dir, prefix) {
    for (const name of fs.readdirSync(dir)) {
      const full = path.join(dir, name);
      const rel = prefix ? prefix + '/' + name : name;
      const st = fs.statSync(full);
      if (st.isDirectory()) walk(full, rel);
      else files.set(rel, { full, ext: path.extname(name).toLowerCase() });
    }
  })(root, '');
  return files;
}

/** MIME types the asset loader would answer with. */
function mimeFor(ext) {
  return {
    '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript',
    '.css': 'text/css', '.json': 'application/json', '.svg': 'image/svg+xml',
    '.png': 'image/png', '.jpg': 'image/jpeg', '.md': 'text/plain', '.txt': 'text/plain',
  }[ext] || 'application/octet-stream';
}

/**
 * Faithful stand-in for the Java objects registered with addJavascriptInterface.
 * They exist in every frame from document start - unlike `window.iappyx`.
 */
function installNativeBridges(window, existingStore) {
  const store = existingStore || Object.create(null);
  const files = Object.create(null);
  const native = {
    iappyxStorage: {
      save: (k, v) => { store[k] = String(v); },
      load: (k) => (k in store ? store[k] : null),
      remove: (k) => { delete store[k]; },
      clear: () => { for (const k in store) delete store[k]; },
      saveFile: (n, c) => { files[n] = String(c); },
      loadFile: (n) => (n in files ? files[n] : null),
      deleteFile: (n) => { delete files[n]; },
      listFiles: () => JSON.stringify(Object.keys(files)),
      listAssets: () => '[]',
    },
    iappyxDevice: {
      getPackageName: () => 'com.applix.harness',
      getAppName: () => 'Harness App',
      getDeviceInfo: () => JSON.stringify({
        brand: 'Harness', model: 'Harness Device', sdk: 33, battery: 88, charging: false,
        screenWidth: 411, screenHeight: 823, density: 2.6, language: 'en',
      }),
      getConnectivity: () => JSON.stringify({ connected: true, type: 'wifi', metered: false }),
      getThemeColors: () => JSON.stringify({
        primary: '#6C8CFF', primaryDark: '#5A79E8', background: '#0B0B12',
        surface: '#171722', onPrimary: '#FFFFFF', onBackground: '#F2F3F7', onSurface: '#F2F3F7',
      }),
    },
    iappyxUi: { getInsets: () => JSON.stringify({ top: 0, bottom: 0, left: 0, right: 0 }) },
  };
  // Every other bridge: any method exists and answers "nothing yet", which is
  // what the real asynchronous bridges do until the native side calls back.
  // Calls are recorded so a test can assert that a bridge was really used.
  const calls = [];
  const generic = () => new Proxy({}, {
    get(target, prop) {
      if (typeof prop !== 'string') return undefined;
      if (!(prop in target)) {
        target[prop] = (...args) => {
          calls.push({ bridge: prop, args });
          // The real bridges answer with a JSON string; an empty object is the
          // "nothing to report" answer, so app code like r.ok keeps working.
          return '{}';
        };
      }
      return target[prop];
    },
  });
  for (const name of ['iappyxStorage', 'iappyxDevice', 'iappyxUi']) {
    native[name] = new Proxy(native[name], {
      get(target, prop) {
        if (prop in target) {
          const value = target[prop];
          if (typeof value === 'function') {
            return (...args) => {
              calls.push({ bridge: name + '.' + String(prop), args });
              return value.apply(target, args);
            };
          }
          return value;
        }
        return (...args) => {
          calls.push({ bridge: name + '.' + String(prop), args });
          return '{}';
        };
      },
    });
  }
  for (const name of ['iappyxCamera', 'iappyxLocation', 'iappyxNotification', 'iappyxVibration',
    'iappyxClipboard', 'iappyxSensor', 'iappyxTts', 'iappyxAlarm', 'iappyxAudio', 'iappyxScreen',
    'iappyxContacts', 'iappyxSms', 'iappyxCalendar', 'iappyxBiometric', 'iappyxNfc', 'iappyxSqlite',
    'iappyxVault', 'iappyxDownload', 'iappyxMedia', 'iappyxHttpClient', 'iappyxSsh', 'iappyxSmb',
    'iappyxTcp', 'iappyxUdp', 'iappyxBle', 'iappyxPush', 'iappyxWifiDirect', 'iappyxNsd',
    'iappyxHttpServer', 'iappyxBluetooth', 'iappyxTasks', 'iappyxWidget', 'iappyxCapabilities',
    'iappyxTrigger', 'iappyxIntent']) {
    native[name] = generic();
  }
  // Bridge methods that really answer with a JSON array.
  native.iappyxTasks = new Proxy({}, {
    get(target, prop) {
      if (prop === 'getScheduled' || prop === 'list' || prop === 'getAll') {
        return () => { calls.push({ bridge: 'iappyxTasks.' + String(prop), args: [] }); return '[]'; };
      }
      return (...args) => {
        calls.push({ bridge: 'iappyxTasks.' + String(prop), args });
        return '{}';
      };
    },
  });
  for (const [name, api] of Object.entries(native)) window[name] = api;
  window.__applixHarnessStore = store;
  window.__applixHarnessCalls = calls;
  window.__applixHarnessReset = function () { for (const k in store) delete store[k]; };
}

/** The `window.iappyx` namespace object, exactly as ShellActivity builds it. */
function buildNamespaceSource() {
  // Copied verbatim from ShellActivity.onPageFinished (evaluateJavascript), so
  // the harness fails for the same reasons the installed app does.
  return 'window.iappyx={' +
    'storage:iappyxStorage,device:iappyxDevice,camera:iappyxCamera,' +
    'location:iappyxLocation,notification:iappyxNotification,' +
    'vibration:iappyxVibration,clipboard:iappyxClipboard,' +
    'sensor:iappyxSensor,tts:iappyxTts,' +
    'alarm:iappyxAlarm,audio:iappyxAudio,screen:iappyxScreen,' +
    'contacts:iappyxContacts,sms:iappyxSms,calendar:iappyxCalendar,' +
    'biometric:iappyxBiometric,' +
    'nfc:iappyxNfc,sqlite:iappyxSqlite,secure:iappyxVault,download:iappyxDownload,media:iappyxMedia,' +
    'httpServer:iappyxHttpServer,httpClient:iappyxHttpClient,ssh:iappyxSsh,smb:iappyxSmb,ble:iappyxBle,' +
    'push:iappyxPush,tcp:iappyxTcp,nsd:iappyxNsd,udp:iappyxUdp,wifiDirect:iappyxWifiDirect,' +
    'save:function(k,v){iappyxStorage.save(k,v)},' +
    'load:function(k){return iappyxStorage.load(k)},' +
    'remove:function(k){iappyxStorage.remove(k)},' +
    'getPackageName:function(){return iappyxDevice.getPackageName()},' +
    'getAppName:function(){return iappyxDevice.getAppName()},' +
    'sharePhoto:function(b){iappyxCamera.sharePhoto(b)},' +
    'shareText:function(t,s){iappyxCamera.shareText(t,s||\'\')},' +
    'bluetooth:iappyxBluetooth,' +
    'tasks:iappyxTasks,' +
    'widget:iappyxWidget,' +
    'trigger:iappyxTrigger,' +
    'intent:iappyxIntent,' +
    'ui:iappyxUi,' +
    'capabilities:function(){return JSON.parse(iappyxCapabilities.get())},' +
    'onTextSelected:function(fn){document.addEventListener(\'selectionchange\',function(){' +
    'var s=window.getSelection();if(s&&s.toString().trim().length>0){fn({text:s.toString().trim()})}' +
    '})}' +
    '};window.applix=window.iappyx;';
}

/** Preview bridge shim: available before every app script. */
function installPreviewBridge(window, store) {
  installNativeBridges(window, store);
  window.eval(buildNamespaceSource());
}

/**
 * Clicks the app's controls and reports whether anything actually happened.
 *
 * This is the only check that can tell a working app from a beautiful
 * screenshot of one. A static mockup has zero runtime errors, a perfect first
 * paint, and every click lands on nothing - `responded` is 0. A real app mutates
 * the DOM, opens a sheet, navigates or writes to its store.
 *
 * Dialogs are stubbed first so a click can never block the probe, and only
 * visible, enabled controls are touched (a hidden dialog template is not a user
 * action).
 */
async function probeInteraction(window) {
  const doc = window.document;
  const noop = () => {};
  try { window.confirm = () => false; } catch (e) { /* frozen */ }
  try { window.alert = noop; } catch (e) { /* frozen */ }
  try { window.prompt = () => null; } catch (e) { /* frozen */ }
  try { window.open = () => null; } catch (e) { /* frozen */ }

  const selector =
    'button, [role="button"], input[type="button"], input[type="submit"], .ax-tab, .ax-nav__item';
  const targets = Array.from(doc.querySelectorAll(selector))
    .filter((el) => {
      if (el.disabled) return false;
      const cs = window.getComputedStyle(el);
      return cs.display !== 'none' && cs.visibility !== 'hidden';
    })
    .slice(0, 8);

  let mutations = 0;
  const observer = new window.MutationObserver((records) => {
    mutations += records.length;
  });
  if (doc.body) {
    observer.observe(doc.body, {
      childList: true, subtree: true, attributes: true, characterData: true,
    });
  }

  const start = mutations;
  const callsBefore = (window.__applixHarnessCalls || []).length;
  let responded = 0;
  for (const el of targets) {
    const snapshot = mutations;
    try { el.click(); } catch (e) { /* handler errors are captured above */ }
    // Let the kit's rAF/transition scheduling finish before measuring.
    await new Promise((resolve) => setTimeout(resolve, 40));
    if (mutations > snapshot) responded++;
  }
  observer.disconnect();

  // A hardware app (torch, vibrate, camera) answers through a bridge instead of
  // painting. That is a real action, so a recorded bridge call counts too.
  const bridgeCalls = (window.__applixHarnessCalls || []).length - callsBefore;
  return {
    clicked: targets.length,
    mutated: mutations - start,
    responded,
    bridgeCalls,
  };
}

async function run(opts) {
  const html = fs.readFileSync(opts.doc, 'utf8');
  const files = readTree(opts.root);
  const errors = [];
  const consoleErrors = [];

  const virtualConsole = new VirtualConsole();
  virtualConsole.on('jsdomError', (e) => errors.push(String(e && e.message ? e.message : e)));
  virtualConsole.on('error', (...args) => consoleErrors.push(args.map(String).join(' ')));

  const loader = new ResourceLoader();
  loader.fetch = (url) => {
    if (!url.startsWith(ORIGIN)) return null;
    const rel = decodeURIComponent(url.slice(ORIGIN.length).split('?')[0].split('#')[0]);
    const entry = files.get(rel);
    if (!entry) return null;
    return Promise.resolve(fs.readFileSync(entry.full));
  };

  const dom = new JSDOM(html, {
    url: ORIGIN + 'index.html',
    runScripts: 'dangerously',
    resources: loader,
    pretendToBeVisual: true,
    virtualConsole,
    beforeParse(window) {
      window.__harnessErrors = [];
      window.addEventListener('error', (e) => {
        const msg = (e && e.message) || 'Script error';
        window.__harnessErrors.push(msg);
      });
      window.addEventListener('unhandledrejection', (e) => {
        window.__harnessErrors.push('Unhandled rejection: ' +
          ((e && e.reason && e.reason.message) || (e && e.reason) || 'unknown'));
      });
      // fetch() against the asset root, like the real WebView does.
      window.fetch = (input) => {
        const url = String(input && input.url ? input.url : input);
        const abs = url.startsWith('http') ? url : new URL(url, ORIGIN).toString();
        if (!abs.startsWith(ORIGIN)) return Promise.reject(new Error('blocked: ' + abs));
        const rel = decodeURIComponent(abs.slice(ORIGIN.length).split('?')[0]);
        const entry = files.get(rel);
        if (!entry) return Promise.reject(new Error('404 ' + rel));
        const body = fs.readFileSync(entry.full, 'utf8');
        return Promise.resolve({
          ok: true, status: 200,
          text: () => Promise.resolve(body),
          json: () => Promise.resolve(JSON.parse(body)),
        });
      };
      // jsdom has no canvas backend; charts only need a context to draw into.
      window.HTMLCanvasElement.prototype.getContext = function () {
        return {
          canvas: this, fillStyle: '', strokeStyle: '', lineWidth: 1, font: '',
          fillRect() {}, clearRect() {}, strokeRect() {}, beginPath() {}, closePath() {},
          moveTo() {}, lineTo() {}, arc() {}, fill() {}, stroke() {}, save() {}, restore() {},
          translate() {}, rotate() {}, scale() {}, setTransform() {}, measureText() { return { width: 0 }; },
          fillText() {}, strokeText() {}, createLinearGradient() { return { addColorStop() {} }; },
          drawImage() {}, putImageData() {}, getImageData() { return { data: [] }; },
        };
      };
      if (opts.mode === 'preview') {
        installPreviewBridge(window, opts.store);
      } else {
        installNativeBridges(window, opts.store);
        // ShellActivity.onPageFinished: runs after `load`, builds window.iappyx.
        window.addEventListener('load', () => {
          window.eval(buildNamespaceSource());
        });
      }
    },
  });

  const { window } = dom;
  await new Promise((r) => setTimeout(r, opts.settle));

  const doc = window.document;
  const body = doc.body;
  // jsdom has no layout and no innerText: measure the text a user would see by
  // dropping script/style/template content from a copy of the body.
  let visibleText = '';
  if (body) {
    const clone = body.cloneNode(true);
    for (const junk of clone.querySelectorAll('script, style, template, noscript')) {
      junk.remove();
    }
    visibleText = (clone.textContent || '').replace(/\s+/g, ' ').trim();
  }
  const controls = doc.querySelectorAll('button, a, input, select, textarea, [onclick], [role="button"]');

  // Elements that are structurally hidden by the cascade.
  let hiddenRoots = 0;
  for (const sel of ['html', 'body', '#app', '#root', 'main', '.ax-page']) {
    const el = doc.querySelector(sel);
    if (!el) continue;
    const cs = window.getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden' || cs.opacity === '0') hiddenRoots++;
  }

  // Optional end-to-end flow: drive the UI like a user and report what happened.
  let flowResult = null;
  if (opts.flow) {
    try {
      flowResult = await opts.flow(window);
    } catch (e) {
      flowResult = { ok: false, detail: 'flow threw: ' + (e && e.message ? e.message : e) };
    }
  }

  // Optional interaction probe: actually click the controls and see whether the
  // app reacts. This is the only check that can tell a working app from a
  // beautiful screenshot of one - a static mockup has zero runtime errors and
  // every click lands on nothing.
  let interaction = null;
  if (opts.interact) {
    try {
      interaction = await probeInteraction(window);
    } catch (e) {
      interaction = { clicked: 0, mutated: 0, responded: 0, error: String(e && e.message ? e.message : e) };
    }
  }

  const result = {
    mode: opts.mode,
    doc: path.basename(opts.doc),
    errors: [...errors, ...(window.__harnessErrors || [])],
    consoleErrors,
    textLength: visibleText.length,
    textSample: visibleText.slice(0, 400),
    controls: controls.length,
    bodyChildren: body ? body.children.length : 0,
    hiddenRoots,
    bridgeAtStart: opts.mode === 'preview',
    fallbackCard: !!doc.getElementById('applix-visible-fallback'),
    errorCard: !!doc.getElementById('applix-runtime-error'),
    errorMessage: (function () {
      const card = doc.getElementById('applix-runtime-error');
      return card ? (card.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 200) : null;
    })(),
  };
  result.flow = flowResult;
  result.interaction = interaction;
  result.store = Object.assign({}, window.__applixHarnessStore || {});
  result.blank = result.textLength < 2 && result.controls === 0;
  // A silent black screen is the bug: nothing rendered AND nothing explained it.
  result.silentFailure = result.blank && !result.errorCard;
  result.ok = !result.blank && result.errors.length === 0 && !result.errorCard;
  dom.window.close();
  return result;
}

if (require.main === module) {
  const opts = parseArgs(process.argv);
  run(opts).then((r) => {
    if (opts.json) {
      console.log(JSON.stringify(r));
    } else {
      console.log(`${r.mode === 'apk' ? 'APK    ' : 'PREVIEW'} ${r.doc}: ` +
        (r.ok ? 'OK' : 'FAIL') +
        ` text=${r.textLength} controls=${r.controls} children=${r.bodyChildren}` +
        (r.hiddenRoots ? ` hiddenRoots=${r.hiddenRoots}` : '') +
        (r.fallbackCard ? ' [fallback-card]' : '') +
        (r.errorCard ? ' [error-card]' : ''));
      for (const e of r.errors) console.log('   error: ' + e);
      for (const e of r.consoleErrors) console.log('   console.error: ' + e);
    }
    process.exit(r.ok ? 0 : 1);
  }).catch((e) => {
    console.error(e);
    process.exit(2);
  });
}

module.exports = { run, ORIGIN };
