#!/usr/bin/env node
/*
 * Prepares one project exactly like the packager does and writes the result to
 * a folder, so tools/e2e/harness.js can run the bytes the APK really ships.
 *
 *   node tools/e2e/prepare.js --project tools/e2e/multifile --out /tmp/prepared
 *   node tools/e2e/prepare.js --doc tools/e2e/fixtures/03-persistent.html --out /tmp/prepared
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { prepareProject, REPO } = require('./prepare-lib');

const DART = process.env.DART || '/opt/dart-3.0.0/dart-sdk/bin/dart';

function parseArgs(argv) {
  const out = {};
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--project') out.project = argv[++i];
    else if (a === '--doc') out.doc = argv[++i];
    else if (a === '--out') out.out = argv[++i];
    else if (a === '--legacy') out.legacy = true;
    else throw new Error('unknown argument: ' + a);
  }
  if (!out.out) throw new Error('--out is required');
  return out;
}

function readProject(projectDir) {
  const files = {};
  (function walk(dir, prefix) {
    for (const name of fs.readdirSync(dir)) {
      const full = path.join(dir, name);
      const rel = prefix ? prefix + '/' + name : name;
      if (fs.statSync(full).isDirectory()) walk(full, rel);
      else files[rel] = fs.readFileSync(full, 'utf8');
    }
  })(projectDir, '');
  const entry = files['index.html'];
  if (entry === undefined) throw new Error('no index.html in ' + projectDir);
  delete files['index.html'];
  return { html: entry, files };
}

function main() {
  const args = parseArgs(process.argv);
  const project = args.project
    ? readProject(path.resolve(args.project))
    : {
        // A single document fixture: no project files. Multi-file projects are
        // prepared with --project.
        html: fs.readFileSync(path.resolve(args.doc), 'utf8'),
        files: {},
      };

  // Step 1: the app-side normalization, executed by the real Dart sources.
  const payload = execFileSync(DART, [path.join(__dirname, 'normalize.dart')], {
    input: JSON.stringify(project),
    cwd: REPO,
    maxBuffer: 64 * 1024 * 1024,
  });
  const normalized = JSON.parse(payload.toString());

  // Step 2: what AppGenerator does on its way into the APK.
  const prepared = prepareProject(normalized, { legacy: !!args.legacy });

  fs.mkdirSync(args.out, { recursive: true });
  fs.writeFileSync(path.join(args.out, 'index.html'), prepared.html);
  for (const [name, body] of Object.entries(prepared.files)) {
    const full = path.join(args.out, name);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, body);
  }
  console.log('prepared -> ' + args.out + ' (' + (1 + Object.keys(prepared.files).length) + ' files)');
}

main();
