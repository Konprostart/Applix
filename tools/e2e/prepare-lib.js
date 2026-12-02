#!/usr/bin/env node
/*
 * The packager half of the pipeline, mirroring AppGenerator.
 *
 * Everything the packager owns is read from the production sources instead of
 * being retyped: the runtime guard comes out of AppGenerator.kt, the stylesheet
 * and the kit script out of assets/. The only hand-written part is the ~25 lines
 * that mirror AppGenerator.applyUiKit/withRuntimeGuard; if those drift, the
 * `pg_kit_injection` check in tools/check_ui_kit.py fails.
 */
'use strict';

const fs = require('fs');
const path = require('path');

const REPO = path.resolve(__dirname, '../..');
const APP = path.join(REPO, 'src/container_app');
const GENERATOR_KT = path.join(APP, 'android/app/src/main/kotlin/com/konprostart/applix/AppGenerator.kt');

function readKitCss() {
  return fs.readFileSync(path.join(APP, 'assets/applix-ui.css'), 'utf8');
}

function readKitJs() {
  return fs.readFileSync(path.join(APP, 'assets/applix-ui.js'), 'utf8');
}

/** The runtime guard as the packager ships it: asset source + script tag. */
function readRuntimeGuard() {
  const js = fs.readFileSync(path.join(APP, 'assets/applix-runtime.js'), 'utf8');
  return '<script id="applix-runtime">\n' + js + '\n</script>';
}

/** Mirrors AppGenerator.injectRuntimeGuard. */
function injectRuntimeGuard(html, guard) {
  if (html.includes('id="applix-runtime"')) return html;
  const open = openHeadEnd(html);
  if (open !== -1) return html.slice(0, open) + '\n' + guard + html.slice(open);
  if (html.includes('<html>')) {
    return html.replace('<html>', '<html>\n<head>\n' + guard + '\n</head>');
  }
  return guard + '\n' + html;
}

/** Index just past the `>` of the real `<head ...>` tag, or -1. */
function openHeadEnd(html) {
  const m = /<head\b[^>]*>/i.exec(html);
  return m ? m.index + m[0].length : -1;
}

/** Mirrors AppGenerator.applyUiKit. */
function applyUiKit(html, css, guard) {
  const lower = html.toLowerCase();
  // The UI kit can be switched off; the runtime guard cannot.
  const optedOut = lower.includes('applix-ui') &&
    (lower.includes('content="off"') || lower.includes("content='off'"));
  const guarded = injectRuntimeGuard(html, guard);
  if (optedOut) return guarded;
  if (!css) return guarded;
  if (guarded.includes('id="applix-ui-kit"')) return guarded;
  const block = '<style id="applix-ui-kit">\n' + css + '\n</style>';
  const open = openHeadEnd(guarded);
  if (open !== -1) return guarded.slice(0, open) + '\n' + block + guarded.slice(open);
  if (guarded.includes('<html>')) return guarded.replace('<html>', '<html>\n<head>\n' + block + '\n</head>');
  return block + '\n' + guarded;
}

/**
 * Takes normalized {html, files} and returns the bytes that go into the APK.
 *
 * `legacy: true` reproduces the pre-0.9.15 pipeline: no runtime guard at all,
 * which is how the black-screen bug shipped. Used to demonstrate the failure.
 */
function prepareProject(normalized, options = {}) {
  const css = readKitCss();
  const guard = options.legacy ? '' : readRuntimeGuard();
  const html = applyUiKit(normalized.html, css, guard);
  const files = { ...normalized.files };
  if (!files['applix-ui.css']) files['applix-ui.css'] = css;
  if (!files['applix-ui.js']) files['applix-ui.js'] = readKitJs();
  return { html, files };
}

module.exports = {
  prepareProject,
  applyUiKit,
  injectRuntimeGuard,
  openHeadEnd,
  readKitCss,
  readKitJs,
  readRuntimeGuard,
  GENERATOR_KT,
  REPO,
};
