#!/usr/bin/env node
/*
 * Proves that a static mockup cannot be shipped as a finished app.
 *
 * 0.9.19 accepted one: a generated document that rendered perfectly, had no
 * JavaScript and five dead controls passed every gate, because every gate asked
 * whether the app *painted*. This test pins both halves of the fix:
 *
 *   1. The deterministic gate (`FunctionalityAudit`, the same code the app runs)
 *      rejects the mockup and the image-as-interface before any APK exists.
 *   2. Executing the app - clicking every control - shows no response at all,
 *      which is what "looks like a picture" means mechanically.
 *
 * The control case is a real app: it must pass the gate and respond to clicks.
 * Without it, a test that blocks everything would look like a success.
 *
 *   node tools/e2e/functional-gate.js
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');

const REPO = path.resolve(__dirname, '../..');
const APP = path.join(REPO, 'src/container_app');
const INVALID = path.join(__dirname, 'fixtures/invalid');
const STARTERS = path.join(APP, 'assets/starters');

/** The Dart SDK, or `dart` from PATH when the pinned one is missing (CI). */
function dartBinary() {
  const pinned = process.env.DART || '/opt/dart-3.0.0/dart-sdk/bin/dart';
  return fs.existsSync(pinned) ? pinned : 'dart';
}

function run(command, args, cwd) {
  try {
    const stdout = execFileSync(command, args, {
      cwd: cwd || REPO,
      stdio: 'pipe',
      maxBuffer: 32 * 1024 * 1024,
      timeout: 240000,
    });
    return { code: 0, out: stdout.toString() };
  } catch (err) {
    return { code: err.status === undefined ? 1 : err.status, out: (err.stdout || '').toString() + (err.stderr || '').toString() };
  }
}

let failures = 0;
function check(name, ok, detail) {
  console.log((ok ? '  ok   ' : '  FAIL ') + name + (ok || !detail ? '' : '\n         ' + detail));
  if (!ok) failures++;
}

/** Scans a directory with the production audit. */
function scan(dir) {
  return run(dartBinary(), [
    'run', 'tool/dart_checks/functionality_scan.dart', dir,
  ], APP);
}

/** Prepares one document exactly as the packager does. */
function prepare(doc) {
  const out = fs.mkdtempSync(path.join(os.tmpdir(), 'applix-gate-'));
  const result = run(process.execPath, [
    path.join(__dirname, 'prepare.js'), '--doc', doc, '--out', out,
  ]);
  if (result.code !== 0) throw new Error('prepare failed: ' + result.out);
  return out;
}

/** Executes the prepared app and clicks every visible control. */
function interaction(prepared) {
  const result = run(process.execPath, [
    path.join(__dirname, 'harness.js'),
    '--root', prepared,
    '--doc', path.join(prepared, 'index.html'),
    '--mode', 'apk',
    '--interact',
    '--json',
  ]);
  if (!result.out.trim()) throw new Error('harness produced no output');
  return JSON.parse(result.out.trim().split('\n').pop());
}

function main() {
  console.log('Static-mockup gate\n');

  // ── 1. The deterministic gate ──────────────────────────────────────────
  const bad = scan(INVALID);
  check('the gate rejects the mockup fixtures',
    bad.code === 1,
    bad.code === 0 ? 'the scanner accepted a static mockup: ' + bad.out.slice(-400) : '');
  check('it names the missing behaviour',
    /no-behavior/.test(bad.out) && /dead-controls/.test(bad.out),
    bad.out.slice(-400));
  check('it names an image used as the interface',
    /image-interface/.test(bad.out),
    bad.out.slice(-400));

  const good = scan(STARTERS);
  check('the gate accepts every shipped starter',
    good.code === 0,
    good.out.slice(-600));

  // ── 2. Execution: does anything actually happen? ───────────────────────
  const mockup = interaction(prepare(path.join(INVALID, 'static-mockup.html')));
  check('the mockup renders without errors (which is why it used to ship)',
    mockup.ok === true && mockup.controls > 0,
    JSON.stringify({ ok: mockup.ok, controls: mockup.controls }));
  check('every click on the mockup does nothing',
    mockup.interaction.responded === 0 &&
    mockup.interaction.mutated === 0 &&
    mockup.interaction.bridgeCalls === 0,
    JSON.stringify(mockup.interaction));

  const real = interaction(prepare(path.join(STARTERS, 'reference.html')));
  check('a real app responds to its controls',
    real.interaction.responded > 0,
    JSON.stringify(real.interaction));

  // ── 3. The prepared mockup is still rejected ───────────────────────────
  // The runtime guard and the UI kit are injected before packaging. Both
  // contain scripts and listeners; if the audit counted them, the prepared
  // bytes - the ones that become the APK - would pass.
  const preparedDir = prepare(path.join(INVALID, 'static-mockup.html'));
  const preparedScan = scan(preparedDir);
  check('the packaged bytes are rejected too (guard and kit excluded)',
    preparedScan.code === 1,
    preparedScan.out.slice(-400));

  console.log('');
  if (failures > 0) {
    console.error(failures + ' check(s) failed');
    process.exit(1);
  }
  console.log('Static-mockup gate passed.');
}

main();
