#!/usr/bin/env node
/*
 * Black-screen regression cases.
 *
 * These are the failure shapes that produced a *completely black* generated app
 * on a real device. Each one is executed against the production runtime guard
 * (src/container_app/assets/applix-runtime.js), which is the same file the
 * preview and the APK inject, so a regression here is a regression in the
 * shipped app.
 *
 *   node tools/e2e/black-screen-cases.js
 *
 * Cases:
 *   1. invisible-body   the screen starts at opacity:0 and the reveal script
 *                       throws. The guard must un-hide the app's own content
 *                       instead of leaving the user on a black screen.
 *   2. never-renders    nothing can be shown. The guard must display a card and
 *                       the card must live outside <body> with !important
 *                       styles, so an invisible <body> cannot hide it too.
 *   3. late-render      the app paints after 5s. Nothing may cover it: the old
 *                       two-shot watchdog left the failure card on top forever.
 *   4. storage-throws   localStorage throws (opaque origin / disabled storage).
 *                       The app must still start and persist through the native
 *                       storage bridge instead of dying on a SecurityError.
 *   5. origin-recorded  the report names the document origin, so "preview works,
 *                       APK is black" is diagnosable from a single dump.
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { JSDOM, VirtualConsole } = require('./node_modules/jsdom');

const REPO = path.resolve(__dirname, '../..');
// APPLIX_GUARD lets the suite be pointed at another build of the guard - used to
// prove that these cases really fail on a regressed guard.
const GUARD_PATH = process.env.APPLIX_GUARD
  || path.join(REPO, 'src/container_app/assets/applix-runtime.js');
const GUARD = fs.readFileSync(GUARD_PATH, 'utf8');

const ORIGIN = 'https://appassets.androidplatform.net/assets/app/index.html';

function document(body) {
  // `body` may start with a <body ...> tag of its own, so the wrapper is added
  // only when it does not.
  const wrapped = /^<body\b/i.test(body)
    ? body.replace(/^<body\b([^>]*)>/i, '<body$1>')
    : '<body>' + body + '</body>';
  return '<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width">' +
    '<script id="applix-runtime">\n' + GUARD + '\n</script></head>' + wrapped + '</html>';
}

function run(body, waitMs, options) {
  options = options || {};
  return new Promise((resolve) => {
    const dom = new JSDOM(document(body), {
      runScripts: 'dangerously',
      url: options.url || ORIGIN,
      pretendToBeVisual: true,
      virtualConsole: new VirtualConsole(),
      beforeParse(win) {
        const store = Object.create(null);
        win.iappyxStorage = {
          save: (k, v) => { store[k] = String(v); },
          load: (k) => (k in store ? store[k] : null),
          remove: (k) => { delete store[k]; },
        };
        win.iappyxDevice = { getPackageName: () => 'x', getAppName: () => 'x' };
        if (options.beforeParse) options.beforeParse(win);
      },
    });
    setTimeout(() => {
      const doc = dom.window.document;
      const card = doc.getElementById('applix-runtime-error');
      const runtime = dom.window.__applixRuntime || {};
      const result = {
        card: !!card,
        cardParent: card && card.parentNode ? card.parentNode.nodeName.toLowerCase() : null,
        cardStyle: card ? String(card.getAttribute('style') || '') : '',
        bodyOpacity: dom.window.getComputedStyle(doc.body).opacity,
        rootOpacity: (function () {
          const root = doc.querySelector('#app');
          return root ? dom.window.getComputedStyle(root).opacity : null;
        })(),
        text: (doc.body.textContent || '').replace(/\s+/g, ' ').trim(),
        errors: runtime.errors || [],
        origin: runtime.origin,
        originUrl: runtime.url,
      };
      dom.window.close();
      resolve(result);
    }, waitMs);
  });
}

const checks = [];
function check(name, ok, detail) {
  checks.push({ name, ok: !!ok, detail });
}

(async () => {
  // 1a. the app's root container is hidden and the reveal script throws
  const hiddenRoot = await run(
    '<div id="app" style="opacity:0"><h1>Inventory</h1><p>3 items in stock</p></div>' +
    '<script>buildRows();document.getElementById("app").style.opacity="1"</script>', 4000);
  check('hidden #app is rescued', hiddenRoot.rootOpacity === '1',
    '#app opacity=' + hiddenRoot.rootOpacity);
  check('hidden #app shows no failure card over working content',
    hiddenRoot.card === false, 'card=' + hiddenRoot.card);
  check('hidden #app records why',
    hiddenRoot.errors.some((e) => /hidden by CSS/.test(e)),
    JSON.stringify(hiddenRoot.errors));

  // 1b. the same at body level
  const invisible = await run(
    '<body style="opacity:0"><div id="app"><h1>Inventory</h1></div>' +
    '<script>buildRows();document.body.style.opacity="1"</script>', 4000);
  check('hidden body is rescued', invisible.bodyOpacity === '1',
    'body opacity=' + invisible.bodyOpacity);
  check('hidden body shows no failure card over working content',
    invisible.card === false, 'card=' + invisible.card);

  // 2. nothing can be rendered -> a card that an invisible body cannot hide
  const never = await run(
    '<div id="app"></div><script>throw new Error("boom at startup")</script>', 4000);
  check('never-renders shows the failure card', never.card === true, 'card=' + never.card);
  check('the card is attached outside <body>', never.cardParent === 'html',
    'parent=' + never.cardParent);
  check('the card styles are !important', /opacity:1 !important/.test(never.cardStyle),
    never.cardStyle.slice(0, 60));
  check('the real error is reported',
    never.errors.some((e) => /boom at startup/.test(e)), JSON.stringify(never.errors));

  // 3. a late paint must not stay covered by the card
  const late = await run(
    '<div id="app"></div><script>setTimeout(function(){' +
    'document.getElementById("app").innerHTML="<h1>Dashboard</h1><p>Ready</p>"},5000)</script>',
    6600);
  check('late-render leaves no card on a working screen', late.card === false,
    'card=' + late.card);

  // 4. localStorage that throws must not kill the app
  const storage = await run(
    '<div id="app"></div><script>localStorage.setItem("k","v");' +
    'document.getElementById("app").textContent="saved:"+localStorage.getItem("k")</script>',
    3000, {
      beforeParse(win) {
        Object.defineProperty(win, 'localStorage', {
          configurable: true,
          get() { throw new Error('SecurityError: access is denied'); },
        });
      },
    });
  check('storage that throws does not stop the app',
    /saved:v/.test(storage.text), storage.text.slice(0, 60));
  check('the storage fallback is reported',
    storage.errors.some((e) => /Web storage/.test(e)), JSON.stringify(storage.errors));

  // 5. the origin is recorded, so preview/APK divergence is diagnosable
  check('the document origin is recorded', storage.origin === 'https://appassets.androidplatform.net',
    String(storage.origin));
  check('the document url is recorded', /assets\/app\/index\.html$/.test(String(storage.originUrl)),
    String(storage.originUrl));

  let failed = 0;
  for (const c of checks) {
    if (!c.ok) failed++;
    console.log((c.ok ? 'PASS  ' : 'FAIL  ') + c.name + (c.ok ? '' : '  <- ' + c.detail));
  }
  console.log(`\nblack-screen cases: ${checks.length - failed}/${checks.length} passing`);
  process.exit(failed ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(2);
});
