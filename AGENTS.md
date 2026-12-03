# Instructions for coding agents working on Applix

Applix is an Android app that generates other Android apps on the device. This
file is the short, permanent contract for anyone - human or agent - changing it.
Read it before touching code, and read
[`docs/RELEASING.md`](docs/RELEASING.md) before releasing.

## 1. The release signing identity is sacred

Every published Applix APK is signed by one certificate:

```
SHA-256 4B:C6:96:17:04:29:FD:83:2D:53:FB:D3:40:DA:9B:13:1A:A4:BB:CF:47:3D:5B:E1:80:41:84:A6:A3:F8:A8:34
CN=Applix, O=Konprostart, C=NL
```

Android identifies an installed app by this certificate. Changing it means every
existing user can never update Applix again - they would have to uninstall it
and lose all their projects.

- **Never** generate a replacement release key.
- **Never** rotate, overwrite, delete, print or log the four GitHub secrets
  (`APPLIX_KEYSTORE_BASE64`, `APPLIX_KEYSTORE_PASSWORD`, `APPLIX_KEY_ALIAS`,
  `APPLIX_KEY_PASSWORD`).
- **Never** publish an APK whose certificate has not been verified.
- The certificate is pinned in `tools/release_identity.py`. `tools/verify_apk.py` checks
  any built APK against it.

This is the *release* key. It is not the key Applix uses to sign the mini-apps it
generates (`KeyManager.kt`, Android Keystore alias `applix_signing_key`). Do not
confuse the two.

## 2. Every completed task ends in a published, signed update

This is the standing workflow, not an optional extra:

1. Make the change.
2. Run the tests and guards (section 4).
3. Commit and push to `main`.
4. Tag the release (`vX.Y.Z`) and push the tag; CI builds, signs and publishes
   the APK. See [`docs/RELEASING.md`](docs/RELEASING.md).
5. Report: version name, `versionCode`, commit SHA, GitHub Actions run ID, the
   release URL and the direct APK download URL.

Do not silently skip step 4. If a genuine permission or technical blocker stops
publication, finish everything else and state the exact blocker.

## 3. Version rules

- `VERSION` is the single source of truth (`<major>.<minor>.<patch>`).
- Every published APK must have a **higher `versionCode`** than the previous one.
  It is derived as `major * 100000000 + minor * 100000 + patch`, so bumping the
  patch is enough. The release workflow compares the new APK against the last
  published one and fails if it did not increase.
- `python3 tools/sync_version.py` propagates the version; CI fails on drift.

## 4. What must pass before a release

```bash
python3 tools/sync_version.py --check
python3 tools/changelog.py --check
python3 tools/gen_bridge_index.py --check
python3 tools/check_*.py            # every static guard
node tools/runtime_probe_check.js
node tools/e2e/run-all.js           # preview vs APK runtime, black screens
```

The last one is the guard for the most important product bug in this project:
**generated apps must never open to a black screen, and the preview must behave
the same as the installed APK.** It runs the whole corpus plus
`tools/e2e/black-screen-cases.js`, which pins the individual black-screen shapes
with exact timing. When you change `assets/applix-runtime.js`, prove the cases
still bite:

```bash
APPLIX_GUARD=<old-guard.js> node tools/e2e/black-screen-cases.js   # must FAIL
node tools/e2e/black-screen-cases.js                               # must PASS
```

`run-all.js` also runs `tools/e2e/kit-sheets.js` first: it loads
`applix-ui.js` on its own and fails if the kit stops exporting `closeAllSheets`
/ `hasOpenSheet` or if a throwing sheet action leaves the overlay open. That
test exists because the runtime guard backfills `closeAllSheets()` for apps that
do not load the kit, so an app-level test alone would silently pass a kit
regression:

```bash
APPLIX_KIT=<old-kit.js> node tools/e2e/kit-sheets.js   # must FAIL
node tools/e2e/kit-sheets.js                           # must PASS
```


### Generation quality is a gate, not a hope

The pipeline has two deterministic promises and one measured one:

1. **A cut-off answer is completed, never shipped.** Providers stop at
   `max_tokens`. `DocumentCompletion` + `GenerationEngine` read
   `stop_reason`/`finish_reason`, ask for the exact continuation and stitch it.
   `create_screen` routes *every* whole-document call through
   `_generateDocument`, so no path can bypass it. Tests:
   `dart run tool/dart_checks/document_completion_check.dart`,
   `dart run tool/dart_checks/generation_engine_check.dart`.
2. **Deterministic repairs run on the path preview and APK share.**
   `DocumentRepair.apply()` is called from `ScriptSanitizer.normalize`, so the
   kit script, viewport, theme color and root height are fixed once for every
   surface. Test: `dart run tool/dart_checks/document_repair_check.dart`.
3. **Quality is measured, not asserted.** `node tools/quality/benchmark.js`
   scores any app on an 11-point rubric (renders, clean, interactive,
   navigation, dashboard, chart, list, empty state, form, persistence, search,
   theme) and runs each app through the real pipeline; `interactive` actually
   clicks the controls, and it is a core criterion. `docs/QUALITY.md` explains
   the rubric.

The system prompt ends with `assets/starters/reference.html` verbatim - a
complete app with navigation, a validated sheet, search, delete confirmation, a
chart, a theme switch and persistence. `tools/check_starter_template.py` fails if
the prompt copy and the shipped file differ. Do not replace it with a toy
skeleton: that is exactly how generated apps became single-screen pages.

`mountScreens(root, { active })` is the only supported way to switch screens
(`<section class="ax-screen" data-screen="id">`). `tools/e2e/kit-screens.js`
pins it.

### The user's request is the source of truth

Applix helps the model fulfil the request; it must never quietly replace it with
Applix's preferred app. This was violated in several places at once and the app
still looked fine, so the rules are now explicit:

- `PromptBuilder.buildRequest` puts the request **first, verbatim**, and the
  design contract after it, explicitly subordinate ("the request above always
  wins"). Do not restore a closing instruction that tells the model to satisfy
  the technical requirements above the request - that single sentence made the
  contract outrank the user.
- `AppPlan.toPromptBlock` must not call the plan binding again; the planner
  **expands** the request. `planner_prompt.md` must not cap screens or demand a
  chart from every app.
- `system_prompt.md` teaches *techniques* from the reference app, not a shape to
  copy. "Keep its shape and replace the domain" is banned.
- `UiAuditor.buildPolishMessage` and `FunctionalityAudit.buildRepairMessage` are
  given the original request and may not impose a dashboard, chart, CRUD or
  settings screen on an app that does not need them.
- `create_screen` keeps `_originalPrompt` and `_requirements` for the whole run.
  `UserRequirements.missing()` compares the finished document against them and
  `_repairMissingRequirements` sends one **targeted** repair naming only what is
  absent. It is advisory by design: it never blocks a build, and a rewrite is
  adopted only if it removes a missing requirement without breaking the app.

Tests that must stay green:

```bash
dart run tool/dart_checks/user_requirements_check.dart
# needs Flutter (CI): test/generation_pipeline_fidelity_test.dart
```

### Continuation must never lose or corrupt work

- Classify an answer **after** stripping a wrapping markdown fence. A complete
  fenced answer is complete; treating it as truncated made the engine append its
  own reply into the HTML and then refuse to build a good app.
- `DocumentCompletion.stitch` must reject refusals (`isRefusal`) - never splice
  "The document is already complete." into a document.
- A provider error during a continuation must return the text produced so far
  with a `GenerationFailure`, not throw it away. `create_screen` keeps it in
  `_lastPartialHtml` and offers **Recover partial**.
- `ProviderLimits` owns the per-provider `max_tokens` and the finish-reason
  vocabulary. Tests: `tool/dart_checks/generation_engine_check.dart` (63
  assertions).

### The generation screen is a builder, not a console

`lib/widgets/generation_log_panel.dart` holds every technical event and the
generated source in one **collapsed** row: provider calls, finish reasons, token
usage, continuation notes, audit decisions and the document itself.

- Collapsed by default; height-capped at about a third of the screen; scrolls
  internally; collapsed again with one tap.
- **New events never expand it.** Expansion is owned by the caller
  (`_showGenLog`) and is never derived from the number of entries.
- A concise status (project name, stage, elapsed, Cancel) stays visible, and an
  error is a complete sentence outside the panel, with **Details**, **Recover
  partial** and **Retry**. Never hide the reason behind an ellipsis.
- The composed request is summarised, not printed into the chat.
  Test: `test/generation_log_panel_test.dart`.

### A generated app must be usable, not just visible

A static mockup renders perfectly, has no JavaScript errors and five controls
that do nothing. Before 0.9.20 every gate in this project passed it, because
every gate asked whether the app *painted*. The build gate now asks whether it
can be *used*.

- `lib/services/functionality_audit.dart` is the gate. Blocking findings:
  `no-behavior`, `dead-controls`, `empty-handlers`, `image-interface`,
  `missing-script`. `no-persistence` is advisory on purpose - an app may store
  its records in the device calendar, SQLite or a server.
- `create_screen._doBuild` refuses to package a blocking finding and offers a
  repair; it never offers "build anyway". `_repairFunctionality` runs before the
  UI polish so a cosmetic rewrite cannot preserve the mockup.
- An image, screenshot or mockup is **never** an interface. The prompt says so,
  `image-interface` blocks it, and the polished-but-dead shape is graded
  `static mockup`.
- A cut-off answer is never built: `_generateDocument` throws instead of
  returning the partial text.
- The runtime probe clicks up to five controls and reports `sampled`/`responded`;
  `RuntimeReport.inert` is fatal except for hardware apps
  (`FunctionalityAudit.usesNativeBridge`), whose buttons answer through a bridge.

Tests that must stay green:

```bash
node tools/e2e/functional-gate.js   # a mockup is rejected, a real app responds
dart run tool/dart_checks/functionality_audit_check.dart   # or run_dart_checks.sh
```

`functional-gate.js` runs inside `tools/e2e/run-all.js`. The Flutter test
(`test/functionality_audit_test.dart`) is the CI gate. Do not weaken either to
make an app pass; fix the app.

### Classic scripts: decide with a lexer, never with a regex

`ScriptSanitizer` answers one question - is this generated script a classic
script or an ES module? The wrong answer silently kills every button.

The decision used to be made with regexes over the raw text:

```dart
RegExp(r'''(^|[;{}()\s])import\s+[^;\n]*\bfrom\s*["']''')
```

A regex cannot tell a statement from a sentence. A comment such as
`// you can import sample data from "seed.json"` matched, so the tag became
`<script type="module">`. Module scope hid `addItem` from the document,
`try{window.addItem = addItem}` threw and was swallowed, and every
`onclick="addItem()"` died with `ReferenceError: addItem is not defined`. The
page still painted - reported as "a picture of an app with broken JavaScript".

- `lib/services/js_lexer.dart` is the only place allowed to decide. Comments are
  not tokens; string, template and regex literals are single opaque tokens.
- `hasImports` means a real **static import statement**. `import(...)`,
  `import.meta`, `obj.import` and `{ import: 1 }` are legal in classic scripts
  and must not convert the tag.
- `stripExports` is token-driven too, so `/export/` and `"export data"` are left
  alone.
- The prompt forbids ES **module statements**, never the word: data
  import/export features are required where the domain has them.

Tests that must stay green:

```bash
cd src/container_app
dart run tool/dart_checks/script_lexer_check.dart    # 49 assertions
# needs Flutter (CI): test/script_sanitizer_regression_test.dart
node ../../tools/e2e/run-all.js --fixtures           # includes 08-import-comment
```

`tools/e2e/fixtures/08-import-comment.html` is the reported shape with a flow
that clicks the inline handler. On the pre-0.9.25 sanitizer it fails with
`items 0 -> 0` and `global addItem=undefined`; it must pass.

### "Fix with AI" must see the project and prove the fix

- `ProjectRepair.buildMessage` sends the **whole project** with filenames, the
  exact console error, the file and line it came from, and the user's original
  request. Sending only `htmlContent` meant a multi-file app's `js/app.js` was
  never visible to the model that was asked to fix it.
- Repairs go through `GenerationEngine`, so a cut-off answer is completed or
  rejected, never applied.
- `RepairValidator` refuses a repair that is unchanged, empty, drops a project
  file, removes an element the app looks up, loses persistence, still calls the
  undefined function, adds module syntax, or returns a fraction of the app.
- The candidate is loaded in the preview **before** it is adopted; a repair that
  still throws is reverted with the reason shown. Success is never claimed for a
  document that has not run.
- `PreviewScreen.onProjectFixed` carries the repaired **files** to
  `create_screen._applyRepairedProject`, which makes them the build input. The
  old `onHtmlFixed` only changed the screen, so Build re-packaged the broken
  original.
- The embedded result has the same Fix action (`Key('preview-fix-ai-key')`); it
  used to show an error banner with no way to act on it.

Tests: `test/project_repair_test.dart`,
`tool/dart_checks/project_repair_check.dart`, and
`tools/check_phase6.py` fails if the pre-0.9.25 shape comes back.

### Overlay helpers are a single API

Generated apps call `openSheet()`, `closeAllSheets()` and `hasOpenSheet()`.
`closeAllSheets()` closes every kit sheet (firing each `onClose` once) and then
sweeps foreign `.ax-sheet-backdrop` nodes, so one call always clears the screen.
A sheet action that throws still closes its sheet and shows the error. Do not
add aliases such as `closeAll()`/`closeSheets()`: `UiAuditor` reports them as
`undefined-helper`, `tools/check_ui_kit.py` pins the exported surface, and the
prompt lists the exact API.

### The shipped templates are binaries - keep them in step with the source

`src/container_app/assets/shell_template*.apk` are build outputs committed to the
repo. CI rebuilds them before packaging, but a local `./build.sh` ships whatever
is committed. They were once two days stale: the shells had moved to the secure
`WebViewAssetLoader` origin while the committed binaries still served the app
from `file://`, where ES modules, same-origin `fetch`, IndexedDB and
`localStorage` all fail - a black screen that the preview never reproduced.

After touching `src/shell_apk/`, `src/shell_apk_web/`, or the version:

```bash
cd src/shell_apk     && gradle --no-daemon --max-workers=2 assembleRelease
cd src/shell_apk_web && gradle --no-daemon --max-workers=2 assembleRelease
cp src/shell_apk/app/build/outputs/apk/release/app-release.apk \
   src/container_app/assets/shell_template.apk
cp src/shell_apk_web/app/build/outputs/apk/release/app-release.apk \
   src/container_app/assets/shell_template_web.apk
python3 tools/check_asset_loader.py   # fails on source/binary drift
python3 tools/check_placeholders.py
```

## 5. Preserve existing work

- Do not reset, discard or "clean up" uncommitted work to make a task easier.
- Do not rewrite or fork the application.
- Do not delete user data, projects, tags or releases.
- Fix remaining problems rather than reverting the fixes that created them.

## 6. Debug builds are never releases

A build without `src/container_app/key.properties` is signed with the Android
debug key. It cannot update an installed Applix and must never be published or
described as an official APK.

- Local: `./build.sh` → `bin/Applix.apk` (debug).
- CI: the `build-checks` artifact is debug-signed; never install it over an
  official build.
- Release assets: only `Applix-<version>-container.apk` is the app. The
  `Applix-<version>-shell-*.apk` files are generator inputs.

Before publishing anything, verify it:

```bash
python3 tools/verify_apk.py --apk <file>.apk --package com.konprostart.applix
```

## 7. Honesty about verification

- Do not claim real-device verification unless a device or emulator was actually
  used. `apksigner` + `aapt` on the produced bytes is not a device test.
- Do not hide errors behind a fake success screen. Generated apps must show a
  readable failure when they fail.
- Do not add insecure debugging interfaces to production apps.
