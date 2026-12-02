# Applix runtime harness

Runs a generated app the way the **installed APK** runs it, and the way the
**preview** runs it, and reports the difference. It needs Node and the Dart SDK -
no Flutter, no emulator, no device.

It exists because of a real P0: generated apps sometimes opened to a black screen
after installation while the preview looked fine. The cause was an environment
difference, so a check that only runs the preview could never have found it.

## Quick start

```bash
cd tools/e2e
npm install
cd ../..

node tools/e2e/run-all.js            # fixtures + multifile + starters
node tools/e2e/run-all.js --fixtures # only tools/e2e/fixtures
```

`DART=/path/to/dart` overrides the Dart SDK (default `/opt/dart-3.0.0/dart-sdk/bin/dart`).

All 59 built-in demo apps live in Kotlin string literals. To include them, extract
them first and point the runner at the folder:

```bash
APPLIX_DEMOS_DIR=/tmp/demos node tools/e2e/run-all.js
```

## What a run does

For every app:

1. **Prepare** - the document goes through the production pipeline, not a
   re-implementation:
   * `normalize.dart` calls the real `ScriptSanitizer` and `DevTextSanitizer`
     from `src/container_app/lib/services/`;
   * `prepare-lib.js` mirrors `AppGenerator.applyUiKit` (UI kit stylesheet +
     `assets/applix-runtime.js`) and `tools/check_runtime_guard.py` keeps the two
     in sync.
2. **Execute** in jsdom, twice:
   * `--mode preview` - the preview's bridge exists before the first app script;
   * `--mode apk` - the native `addJavascriptInterface` objects exist from
     document start and `window.iappyx` is rebuilt by the shipped runtime guard.
3. **Drive** the app (`flows.js`): click a button, navigate between screens, add a
   record, filter a dashboard, read a bundled JSON file over `fetch`.
4. **Restart** the app with the data the first run saved, so persistence is
   checked across a boot.

A row that is OK in preview and ERR in APK is a **DIVERGENT** app: it works on the
developer's screen and breaks after install.

Before the corpus, `run-all.js` runs `kit-sheets.js`, which loads
`assets/applix-ui.js` on its own and unit-tests the overlay API:
`closeAllSheets()` must close every sheet (each `onClose` once), `hasOpenSheet()`
must stop reporting a sheet that is closing, and a throwing action must still
close its sheet and surface the error. It exists because the runtime guard
backfills `closeAllSheets()` for apps that do not load the kit, so an app-level
test would not catch a kit-only regression:

```bash
APPLIX_KIT=<old-kit.js> node tools/e2e/kit-sheets.js   # must FAIL
node tools/e2e/kit-sheets.js                           # must PASS
```

Flows may be `async` (the harness awaits them). `starter/expensetracker` uses
that to observe the 240 ms sheet close instead of guessing from a synchronous
snapshot: a sheet that never closes used to make the flow report success.

## Reproducing the black screen (before/after)

`--legacy` prepares a document with the pre-0.9.15 pipeline: no runtime guard,
`window.iappyx` only after `load`. On the *shipped* starter app this is enough:

```bash
# before
node tools/e2e/prepare.js --legacy --out /tmp/old \
  --doc src/container_app/assets/starters/counter.html
node tools/e2e/harness.js --mode apk --doc /tmp/old/index.html --root /tmp/old
#   error: Uncaught [ReferenceError: iappyx is not defined]

# after
node tools/e2e/prepare.js --out /tmp/new \
  --doc src/container_app/assets/starters/counter.html
node tools/e2e/harness.js --mode apk --doc /tmp/new/index.html --root /tmp/new
#   APK index.html: OK
```

## Fixtures

| Fixture | Covers |
|---|---|
| `01-static` | static markup, no JavaScript, one button |
| `02-multiscreen` | three screens and navigation |
| `03-persistent` | form, list, data saved through the bridge, survives restart |
| `04-dashboard` | KPIs, an SVG chart, live filtering |
| `05-bridge` | UI built by a script that uses the native bridge on its first line |
| `multifile/` | `index.html` + `css/` + `js/` + a `fetch()`ed JSON asset |
| `fixtures/broken/*` | apps that must **fail visibly**, not silently |

The `broken/` fixtures are the negative test: a crash before the first render, a
screen stuck at `opacity: 0`, black text on a black background and an app that
renders nothing at all. Each of them has to show the "The app did not start" card
with the real error. `silentBlackScreens=0` in the summary is the assertion that
matters.

## Inspecting a single app

```bash
node tools/e2e/prepare.js --doc tools/e2e/fixtures/05-bridge.html --out /tmp/app
node tools/e2e/harness.js --mode apk --doc /tmp/app/index.html --root /tmp/app --json
```

## Checking the bytes that land in an APK

```bash
node tools/e2e/prepare.js --doc tools/e2e/fixtures/05-bridge.html --out /tmp/app
python3 tools/e2e/pack-apk.py --app /tmp/app --out /tmp/app.apk --extract /tmp/app-assets
node tools/e2e/harness.js --mode apk \
  --doc /tmp/app-assets/assets/app/index.html \
  --root /tmp/app-assets/assets/app
```

`pack-apk.py` performs the same asset step as `ApkInjector` (`assets/app/<name>`)
on the shipped `shell_template_web.apk`. It does not patch the manifest or sign
the APK - that needs the Android toolchain - so this verifies the shipped
HTML/CSS/JS bytes and their paths, not the install.

## Proving the harness mirrors the packager

`prepare-lib.js` mirrors `AppGenerator.applyUiKit` in JavaScript. To prove the
mirror is faithful, compile the real Kotlin and compare every document:

```bash
KOTLIN_CLASSPATH=<kotlin-compiler-embeddable.jar>:<kotlin-stdlib.jar>:... \
  node tools/e2e/kotlin-parity.js
```

It prints `kotlin == js: N/N`. The compiler is not part of the normal toolchain,
so the script skips itself when `KOTLIN_CLASSPATH` is unset.

## Limits

* jsdom has no layout engine. Visibility is decided from computed styles,
  `getBoundingClientRect` being zero everywhere, and the text/background colors
  that jsdom does resolve (inherited `color` is walked up the tree manually).
* Bridge methods answer `'{}'` (empty JSON) and never call back, which is what
  the real asynchronous bridges do until the native side answers.
* This is not a device test. It cannot catch a WebView version difference, a
  renderer crash or a signing/install problem.
