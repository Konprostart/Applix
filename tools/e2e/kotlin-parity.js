#!/usr/bin/env node
/*
 * Proves that the JS mirror used by the harness (prepare-lib.js) is byte-for-byte
 * what the real Kotlin packager does, so an e2e run is not testing a fiction.
 *
 * It extracts the companion object from AppGenerator.kt, compiles it with the
 * Kotlin compiler and compares `applyUiKit` against the JS mirror for every
 * document in the corpus.
 *
 * The compiler is not part of the normal toolchain, so this is optional and
 * skipped unless KOTLIN_CLASSPATH points at the jars:
 *
 *   curl -O .../kotlin-compiler-embeddable-1.9.22.jar      (and kotlin-stdlib,
 *   kotlin-script-runtime, kotlin-reflect, kotlinx-coroutines-core-jvm,
 *   trove4j, annotations)
 *
 *   KOTLIN_CLASSPATH=/tmp/kc/kce.jar:/tmp/kc/kstd.jar:... \
 *     node tools/e2e/kotlin-parity.js
 */
'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const {
  applyUiKit, readKitCss, readRuntimeGuard, GENERATOR_KT, REPO,
} = require('./prepare-lib');

const APP = path.join(REPO, 'src/container_app');
const KOTLIN_CLASSPATH = process.env.KOTLIN_CLASSPATH;

function main() {
  if (!KOTLIN_CLASSPATH) {
    console.log('skipped: set KOTLIN_CLASSPATH to the Kotlin compiler jars');
    return 0;
  }
  const source = fs.readFileSync(GENERATOR_KT, 'utf8');
  const start = source.indexOf('    companion object {');
  const end = source.indexOf('    private val injector');
  if (start === -1 || end === -1) throw new Error('cannot extract the companion object');

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'applix-kotlin-'));
  const file = path.join(tmp, 'Parity.kt');
  fs.writeFileSync(file, [
    'class AppGenerator(private val context: Any?) {',
    source.slice(start, end),
    '}',
    'fun main(args: Array<String>) {',
    '    val html = java.io.File(args[0]).readText()',
    '    val css = java.io.File(args[1]).readText()',
    '    val js = java.io.File(args[2]).readText()',
    '    print(AppGenerator.applyUiKit(html, css, AppGenerator.wrapRuntimeGuard(js)))',
    '}',
    '',
  ].join('\n'));

  const [compilerJars, ...rest] = KOTLIN_CLASSPATH.split(':');
  const compileClasspath = rest.join(':');
  execFileSync('java', [
    '-cp', KOTLIN_CLASSPATH,
    'org.jetbrains.kotlin.cli.jvm.K2JVMCompiler',
    '-classpath', compileClasspath,
    '-d', path.join(tmp, 'out'),
    file,
  ], { stdio: 'inherit' });

  const runtimeJs = path.join(APP, 'assets/applix-runtime.js');
  const cssPath = path.join(APP, 'assets/applix-ui.css');
  const css = readKitCss();
  const guard = readRuntimeGuard();
  const classpath = [path.join(tmp, 'out'), compileClasspath].join(':');

  const dirs = [
    path.join(__dirname, 'fixtures'),
    path.join(__dirname, 'fixtures/broken'),
    path.join(APP, 'assets/starters'),
    process.env.APPLIX_DEMOS_DIR,
  ].filter(Boolean);

  let total = 0;
  let identical = 0;
  for (const dir of dirs) {
    if (!fs.existsSync(dir)) continue;
    for (const name of fs.readdirSync(dir).sort()) {
      if (!name.endsWith('.html')) continue;
      const file = path.join(dir, name);
      const html = fs.readFileSync(file, 'utf8');
      const kotlin = execFileSync('java', ['-cp', classpath, 'ParityKt', file, cssPath, runtimeJs], {
        maxBuffer: 64 * 1024 * 1024,
      }).toString();
      const js = applyUiKit(html, css, guard);
      total++;
      if (kotlin === js) {
        identical++;
      } else {
        console.log('MISMATCH: ' + name);
        console.log('  kotlin: ' + kotlin.slice(0, 200).replace(/\n/g, '\\n'));
        console.log('  js    : ' + js.slice(0, 200).replace(/\n/g, '\\n'));
      }
    }
  }
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(`kotlin == js: ${identical}/${total}`);
  return identical === total ? 0 : 1;
}

process.exit(main());
