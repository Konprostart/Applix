#!/usr/bin/env node
/*
 * Applix app-quality benchmark.
 *
 * Measures whether an app is a *professional application* rather than a page that
 * renders: navigation, dashboard numbers, a chart, a real list with an empty
 * state, a validated form, persistence, search, and a theme switch. Static
 * features are read from the document **after** the production pipeline has
 * transformed it (script normalization, UI kit injection, runtime guard), and the
 * runtime column comes from actually executing it in the APK-equivalent harness.
 *
 * It is deliberately not a "does it render" check: a blank page scores 0.
 *
 *   node tools/quality/benchmark.js                     # starters
 *   node tools/quality/benchmark.js --dir /tmp/generated # any folder of .html
 *   node tools/quality/benchmark.js --json
 *
 * The seven briefs in BRIEFS are the target domains. With --brief <id> only the
 * candidate apps whose text matches that domain are scored, which is how a folder
 * of model output is graded per brief.
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');

const REPO = path.resolve(__dirname, '../..');
const STARTERS = path.join(REPO, 'src/container_app/assets/starters');

/** Target domains: a generated app for the brief should hit the same bar. */
const BRIEFS = [
  { id: 'expense', title: 'Expense Tracker', keywords: /expense|spend|budget|ledger|receipt/i },
  { id: 'inventory', title: 'Inventory Management', keywords: /inventory|stock|warehouse|sku|supplier/i },
  { id: 'restaurant', title: 'Restaurant Management', keywords: /restaurant|menu|order|table|kitchen/i },
  { id: 'crm', title: 'CRM', keywords: /crm|customer|lead|contact|deal|client/i },
  { id: 'ecommerce', title: 'E-commerce', keywords: /cart|product|shop|checkout|store/i },
  { id: 'booking', title: 'Booking System', keywords: /booking|appointment|reservation|schedule|slot/i },
  { id: 'analytics', title: 'Business Analytics', keywords: /dashboard|analytics|report|metric|revenue/i },
];

/**
 * The rubric. Every entry is worth 10 points; a professional app reaches most of
 * them, a toy page reaches almost none.
 */
const RUBRIC = [
  {
    id: 'renders',
    weight: 10,
    label: 'renders with real content',
    test: ({ runtime }) => runtime.textLength > 0 && runtime.controls > 0,
  },
  {
    id: 'clean',
    weight: 10,
    label: 'no runtime errors or failure card',
    test: ({ runtime }) => runtime.errors.length === 0 && !runtime.errorCard,
  },
  {
    // The one criterion a mockup cannot fake. Every other rule here is a regex
    // over the source; this one clicks the controls and counts what moved.
    id: 'interactive',
    weight: 10,
    label: 'controls actually do something when clicked',
    test: ({ runtime }) => {
      const i = runtime.interaction;
      return !!i && (i.responded > 0 || i.bridgeCalls > 0);
    },
  },
  {
    id: 'navigation',
    weight: 10,
    label: 'multiple screens with a router',
    test: ({ html }) =>
      /mountScreens\s*\(/.test(html) ||
      (html.match(/class="[^"]*\bax-screen\b/g) || []).length >= 2,
  },
  {
    id: 'dashboard',
    weight: 10,
    label: 'dashboard summary / stats',
    test: ({ html }) =>
      /ax-stat|ax-num|summary__total|class="[^"]*\bsummary\b/.test(html),
  },
  {
    id: 'chart',
    weight: 10,
    label: 'a real chart',
    test: ({ html }) =>
      /donut\s*\(|barChart\s*\(|sparkline\s*\(|<canvas|ax-chart|ax-sparkline/.test(html),
  },
  {
    id: 'list',
    weight: 10,
    label: 'record list with an empty state',
    test: ({ html }) => /ax-list|ax-row/.test(html) && /ax-empty/.test(html),
  },
  {
    id: 'form',
    weight: 10,
    label: 'form with validation feedback',
    test: ({ html }) =>
      /<(input|select)\b/.test(html) && /showError\s*\(|openSheet\s*\(/.test(html),
  },
  {
    id: 'persistence',
    weight: 10,
    label: 'saves and restores data',
    test: ({ html }) => /iappyx\.save|applix\.save/.test(html) &&
      /iappyx\.load|applix\.load/.test(html),
  },
  {
    id: 'search',
    weight: 10,
    label: 'search or filters',
    test: ({ html }) => /type="search"|ax-search|ax-segmented|ax-chip/.test(html),
  },
  {
    id: 'theme',
    weight: 10,
    label: 'theme handling (dark/light)',
    test: ({ html }) => /data-applix-theme|theme-color|prefers-color-scheme/.test(html),
  },
];

function parseArgs(argv) {
  const opts = { dirs: [], json: false, brief: null, verbose: false };
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--dir') opts.dirs.push(argv[++i]);
    else if (a === '--json') opts.json = true;
    else if (a === '--verbose') opts.verbose = true;
    else if (a === '--brief') opts.brief = argv[++i];
    else throw new Error('unknown argument: ' + a);
  }
  if (!opts.dirs.length) opts.dirs.push(STARTERS);
  return opts;
}

function collect(dirs) {
  const out = [];
  for (const dir of dirs) {
    if (!fs.existsSync(dir)) continue;
    for (const name of fs.readdirSync(dir).sort()) {
      if (!name.endsWith('.html')) continue;
      out.push({ name: path.basename(name, '.html'), file: path.join(dir, name) });
    }
  }
  return out;
}

function prepare(file, workRoot) {
  const dir = fs.mkdtempSync(path.join(workRoot, 'app-'));
  execFileSync(process.execPath, [
    path.join(REPO, 'tools/e2e/prepare.js'), '--out', dir, '--doc', file,
  ], { cwd: REPO, stdio: 'pipe' });
  return dir;
}

function runtimeFacts(dir) {
  // The harness exits non-zero when the app fails; that is a *result*, not an
  // error - a broken app must score 0 rather than abort the whole benchmark.
  let stdout;
  try {
    stdout = execFileSync(process.execPath, [
      path.join(REPO, 'tools/e2e/harness.js'),
      '--mode', 'apk',
      '--doc', path.join(dir, 'index.html'),
      '--root', dir,
      '--interact',
      '--json',
    ], { cwd: REPO, stdio: 'pipe', maxBuffer: 16 * 1024 * 1024 });
  } catch (err) {
    if (!err.stdout) throw err;
    stdout = err.stdout;
  }
  return JSON.parse(stdout.toString());
}

function scoreApp(candidate, workRoot) {
  const dir = prepare(candidate.file, workRoot);
  const runtime = runtimeFacts(dir);
  // The document as the WebView receives it, after every pipeline transform.
  const html = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  const results = RUBRIC.map((rule) => ({
    id: rule.id,
    label: rule.label,
    weight: rule.weight,
    passed: !!rule.test({ html, runtime }),
  }));
  const score = results.reduce((sum, r) => sum + (r.passed ? r.weight : 0), 0);
  return {
    name: candidate.name,
    score,
    max: RUBRIC.reduce((s, r) => s + r.weight, 0),
    results,
    missing: results.filter((r) => !r.passed).map((r) => r.id),
    textLength: runtime.textLength,
    controls: runtime.controls,
    interaction: runtime.interaction,
    errors: runtime.errors,
    preparedBytes: html.length,
  };
}

/**
 * Criteria a *business* app cannot be missing. Score alone is not enough: a small
 * utility can score 80 by persisting and drawing a chart while still being one
 * screen with no form, which is exactly the shape this benchmark exists to catch.
 */
const CORE = ['renders', 'clean', 'interactive', 'navigation', 'list', 'form', 'persistence'];

function grade(score, max, missing = [], interaction = null) {
  const missingCore = missing.filter((id) => CORE.includes(id));
  const pct = (score / max) * 100;
  // A page whose every control does nothing is not a prototype: it is a picture
  // of an app, and it is named that way so a report cannot blur the two.
  if (interaction && interaction.clicked > 0 && interaction.responded === 0 &&
      interaction.bridgeCalls === 0) {
    return 'static mockup';
  }
  if (!missingCore.length && pct >= 95) return 'professional';
  if (!missingCore.length) return 'usable';
  if (missing.includes('renders')) return 'toy';
  return 'prototype';
}

function main() {
  const opts = parseArgs(process.argv);
  const workRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'applix-bench-'));
  let candidates = collect(opts.dirs);
  if (opts.brief) {
    const brief = BRIEFS.find((b) => b.id === opts.brief);
    if (!brief) throw new Error('unknown brief: ' + opts.brief);
    candidates = candidates.filter((c) => {
      const text = fs.readFileSync(c.file, 'utf8');
      return brief.keywords.test(text) || brief.keywords.test(c.name);
    });
  }
  if (!candidates.length) {
    console.error('no candidate apps found in ' + opts.dirs.join(', '));
    process.exit(2);
  }

  const results = candidates.map((c) => scoreApp(c, workRoot));
  results.sort((a, b) => b.score - a.score);

  if (opts.json) {
    console.log(JSON.stringify({ results, briefs: BRIEFS }, null, 2));
    return;
  }

  const max = RUBRIC.reduce((s, r) => s + r.weight, 0);
  console.log('Applix app-quality benchmark (rubric: ' + RUBRIC.length +
    ' criteria x ' + RUBRIC[0].weight + ' points)\n');
  for (const r of results) {
    const bar = '\u2588'.repeat(Math.round((r.score / max) * 20))
      .padEnd(20, '\u00B7');
    console.log(
      `${String(r.score).padStart(3)}/${max}  ${bar}  ${grade(r.score, max, r.missing, r.interaction).padEnd(13)} ${r.name}`);
    if (r.missing.length) console.log('            missing: ' + r.missing.join(', '));
    if (opts.verbose) {
      if (r.interaction) {
        console.log('            interaction: clicked=' + r.interaction.clicked +
          ' responded=' + r.interaction.responded +
          ' mutations=' + r.interaction.mutated +
          ' bridges=' + r.interaction.bridgeCalls);
      }
      for (const e of r.errors) console.log('            error: ' + e);
    }
  }
  const avg = results.reduce((s, r) => s + r.score, 0) / results.length;
  console.log('\naverage ' + avg.toFixed(1) + '/' + max +
    '   apps=' + results.length);
  console.log('core requirements: ' + CORE.join(', '));
  console.log('(the rubric targets business/data apps; a tiny utility is not ' +
    'expected to reach "usable")');
  console.log('\nBriefs used for generated output: ' +
    BRIEFS.map((b) => b.id).join(', '));
}

main();
