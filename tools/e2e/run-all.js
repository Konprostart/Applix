#!/usr/bin/env node
/*
 * Runs the whole corpus through the real pipeline and both execution models.
 *
 *   node tools/e2e/run-all.js            # fixtures + starters + demos
 *   node tools/e2e/run-all.js --fixtures # only tools/e2e/fixtures
 *   node tools/e2e/run-all.js --verbose
 *
 * Every app is prepared with the production transform (Dart normalization, UI
 * kit, runtime guard) and then executed in jsdom twice: once with the preview's
 * bridge timing and once with the installed APK's bridge timing. A row that is
 * OK in PREVIEW and FAIL in APK is a preview/production divergence - the class
 * of bug that ships a black screen.
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const { run } = require('./harness');
const { flows } = require('./flows');
const { prepareProject } = require('./prepare-lib');

const REPO = path.resolve(__dirname, '../..');
const DART = process.env.DART || '/opt/dart-3.0.0/dart-sdk/bin/dart';

function arg(name) {
  return process.argv.includes(name);
}

function collectProjects() {
  const projects = [];
  const fixtures = path.join(__dirname, 'fixtures');
  if (fs.existsSync(fixtures)) {
    for (const name of fs.readdirSync(fixtures).sort()) {
      if (!name.endsWith('.html')) continue;
      const full = path.join(fixtures, name);
      projects.push({
        name: name.replace(/\.html$/, ''),
        html: fs.readFileSync(full, 'utf8'),
        files: {},
        source: 'fixture',
        // Fixtures 06/07 are hidden-by-CSS screens whose reveal script throws:
        // the guard must rescue them, so they render despite the error.
        expect: /invisible|hidden/.test(name) ? 'rescued' : 'renders',
      });
    }
  }
  // fixtures/broken: the app is expected to FAIL, but visibly. The runtime
  // guard must show a readable card instead of leaving a black screen.
  const broken = path.join(__dirname, 'fixtures/broken');
  if (fs.existsSync(broken)) {
    for (const name of fs.readdirSync(broken).sort()) {
      if (!name.endsWith('.html')) continue;
      projects.push({
        name: 'broken/' + name.replace(/\.html$/, ''),
        html: fs.readFileSync(path.join(broken, name), 'utf8'),
        files: {},
        source: 'broken',
        expect: 'reports-error',
      });
    }
  }
  const multi = path.join(__dirname, 'multifile');
  if (!arg('--fixtures') && fs.existsSync(multi)) {
    const files = {};
    let html = null;
    (function walk(dir, prefix) {
      for (const name of fs.readdirSync(dir)) {
        const full = path.join(dir, name);
        const rel = prefix ? prefix + '/' + name : name;
        if (fs.statSync(full).isDirectory()) walk(full, rel);
        else if (rel === 'index.html') html = fs.readFileSync(full, 'utf8');
        else files[rel] = fs.readFileSync(full, 'utf8');
      }
    })(multi, '');
    projects.push({ name: 'multifile', html, files, source: 'multifile', expect: 'renders' });
  }
  if (!arg('--fixtures')) {
    const starters = path.join(REPO, 'src/container_app/assets/starters');
    if (fs.existsSync(starters)) {
      for (const name of fs.readdirSync(starters).sort()) {
        if (!name.endsWith('.html')) continue;
        projects.push({
          name: 'starter/' + name.replace(/\.html$/, ''),
          html: fs.readFileSync(path.join(starters, name), 'utf8'),
          files: {},
          source: 'starter',
          expect: 'renders',
        });
      }
    }
    const demos = process.env.APPLIX_DEMOS_DIR;
    if (demos && fs.existsSync(demos)) {
      for (const name of fs.readdirSync(demos).sort()) {
        if (!name.endsWith('.html')) continue;
        projects.push({
          name: 'demo/' + name.replace(/\.html$/, ''),
          html: fs.readFileSync(path.join(demos, name), 'utf8'),
          files: {},
          source: 'demo',
          expect: 'renders',
        });
      }
    }
  }
  return projects;
}

/** Dart normalization for the whole corpus in one process. */
function normalizeAll(projects) {
  const payload = JSON.stringify({
    items: projects.map((p) => ({ html: p.html, files: p.files })),
  });
  const out = execFileSync(DART, [path.join(__dirname, 'normalize.dart'), '--batch'], {
    input: payload,
    cwd: REPO,
    maxBuffer: 256 * 1024 * 1024,
  });
  return JSON.parse(out.toString()).items;
}

async function main() {
  // The kit's own overlay API, tested without the runtime guard's fallback.
  // Without this, removing closeAllSheets() from the kit would be masked by the
  // guard backfill and no app-level test would notice.
  execFileSync(process.execPath, [path.join(__dirname, 'kit-sheets.js')], {
    stdio: 'inherit',
    cwd: REPO,
  });
  // The kit's screen router, same reasoning: navigation is the structural
  // difference between a page and an app, and an app-level test cannot tell a
  // kit regression from an app that stopped calling it.
  execFileSync(process.execPath, [path.join(__dirname, 'kit-screens.js')], {
    stdio: 'inherit',
    cwd: REPO,
  });
  // A mockup renders; it just cannot be used. This is the only check in the
  // suite that executes the controls and measures whether anything happened, so
  // it is what keeps a beautiful static page from being called a working app.
  execFileSync(process.execPath, [path.join(__dirname, 'functional-gate.js')], {
    stdio: 'inherit',
    cwd: REPO,
  });

  const projects = collectProjects();
  if (!projects.length) {
    console.error('no projects found');
    process.exit(2);
  }
  const normalized = normalizeAll(projects);

  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'applix-e2e-'));
  const rows = [];
  for (let i = 0; i < projects.length; i++) {
    const project = projects[i];
    const prepared = prepareProject(normalized[i]);
    const dir = path.join(tmpRoot, project.name.replace(/[^a-z0-9_-]/gi, '_'));
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, 'index.html'), prepared.html);
    for (const [name, body] of Object.entries(prepared.files)) {
      const full = path.join(dir, name);
      fs.mkdirSync(path.dirname(full), { recursive: true });
      fs.writeFileSync(full, body);
    }

    const flow = flows[project.name];
    const preview = await run({
      mode: 'preview', doc: path.join(dir, 'index.html'), root: dir, settle: 1500, flow,
    });
    const apk = await run({
      mode: 'apk', doc: path.join(dir, 'index.html'), root: dir, settle: 1500, flow,
    });

    // Restart the app with the data the first run persisted.
    let restart = null;
    if (flow && apk.store && Object.keys(apk.store).length > 0) {
      restart = await run({
        mode: 'apk', doc: path.join(dir, 'index.html'), root: dir, settle: 1200,
        store: apk.store,
      });
    }
    // An app that must fail has only one requirement: the user is told why.
    const reports = apk.errorCard && !!(apk.errorMessage || '').length > 0;
    const flowOk = !flow || (preview.flow && preview.flow.ok && apk.flow && apk.flow.ok);
    // After a restart the app must read back what it saved.
    const restartExpect = {
      '03-persistent': 'Harness note',
      '05-bridge': 'Visits: 2',
      'starter/expensetracker': 'Coffee',
      'starter/reference': 'Client dinner',
      'starter/inventory': 'Copper pipe 2 m',
    }[project.name];
    const restartOk = !restartExpect ||
      !!(restart && restart.textSample && restart.textSample.includes(restartExpect));
    // 'rescued': the app's own reveal script throws (so errors are expected),
    // but the runtime guard must un-hide the screen and show the real UI.
    // A card, a blank screen or lost accessibility here is a black screen.
    const rescued = apk.textLength > 0 && !apk.errorCard && !apk.blank;
    const passes = project.expect === 'reports-error'
      ? reports && !apk.silentFailure
      : project.expect === 'rescued'
        ? rescued && preview.textLength > 0
        : apk.ok && preview.ok && flowOk && restartOk;
    const row = {
      name: project.name,
      source: project.source,
      expect: project.expect,
      preview,
      apk,
      passes,
      divergent: project.expect === 'renders' && preview.ok && !apk.ok,
      silent: apk.silentFailure,
      restart,
    };
    rows.push(row);

    const mark = (r) => (r.ok ? 'OK  ' : 'ERR ');
    const verdict = passes ? 'PASS' : 'FAIL';
    console.log(
      `${verdict} ${mark(preview)} ${mark(apk)} ${row.divergent ? 'DIVERGENT ' : '          '} ${project.name}` +
      `  [p:text=${preview.textLength} c=${preview.controls}] [a:text=${apk.textLength} c=${apk.controls}]` +
      (apk.fallbackCard ? ' [fallback-card]' : '') +
      (apk.errorCard ? ' [error-card]' : '')
    );
    if (project.expect === 'reports-error' && apk.errorMessage) {
      console.log('        shown to the user: ' + apk.errorMessage);
    }
    if (flow) {
      const describe = (r) => (r && r.ok ? 'ok  ' : 'FAIL') + ' ' + ((r && r.detail) || '');
      console.log('        flow preview: ' + describe(preview.flow));
      console.log('        flow apk    : ' + describe(apk.flow));
    }
    if (restart) {
      const kept = restart.textSample && restart.textSample.includes(restartExpect || '');
      console.log('        restart     : ' + (kept
        ? 'data persisted (' + restartExpect + ')'
        : 'DATA LOST (expected "' + restartExpect + '")'));
    }
    if (arg('--verbose') || !passes) {
      for (const e of apk.errors) console.log('        apk error: ' + e);
      if (!apk.ok && apk.textSample) console.log('        apk text: ' + apk.textSample.slice(0, 100));
    }
    if (!preview.ok && project.expect !== 'reports-error') {
      for (const e of preview.errors) console.log('        preview error: ' + e);
    }
  }

  const failures = rows.filter((r) => !r.passes);
  const divergences = rows.filter((r) => r.divergent);
  const fallbackCards = rows.filter((r) => r.apk.fallbackCard);
  const silent = rows.filter((r) => r.silent);
  console.log('\n' + '='.repeat(72));
  console.log(`apps=${rows.length}  passing=${rows.length - failures.length}  ` +
    `failing=${failures.length}  divergent=${divergences.length}  ` +
    `falseFallbackCards=${fallbackCards.length}  silentBlackScreens=${silent.length}`);
  if (failures.length) {
    console.log('failed: ' + failures.map((r) => r.name).join(', '));
  }
  if (fallbackCards.length) {
    console.log('fallback card injected in: ' + fallbackCards.map((r) => r.name).join(', '));
  }
  if (silent.length) {
    console.log('SILENT BLACK SCREEN in: ' + silent.map((r) => r.name).join(', '));
  }

  if (arg('--json')) console.log(JSON.stringify(rows, null, 2));
  fs.rmSync(tmpRoot, { recursive: true, force: true });

  // The corpus runs whole applications; these cases pin the individual black
  // screens the runtime guard exists to prevent, with exact timing. They are
  // part of the same gate: a regression in either one fails the run.
  let casesOk = true;
  try {
    execFileSync(process.execPath, [path.join(__dirname, 'black-screen-cases.js')],
      { stdio: 'inherit' });
  } catch (e) {
    casesOk = false;
  }

  process.exit(failures.length || !casesOk ? 1 : 0);
}

main().catch((e) => {
  console.error(e);
  process.exit(2);
});
