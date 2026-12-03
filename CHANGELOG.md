# Changelog

All notable changes to Applix are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Nothing yet.

## [0.9.25] - 2026-12-12

Applix was corrupting valid generated JavaScript, and "Fix with AI" could not
repair anything. Both are fixed at the source, with regression tests that fail
on the old code.

### The corruption: a comment containing the word `import`

`ScriptSanitizer` decided whether a script was classic or an ES module with
regexes over the raw text:

```dart
RegExp(r'''(^|[;{}()\s])import\s+[^;\n]*\bfrom\s*["']''')
```

A regex cannot tell a statement from a sentence. An ordinary comment -

```js
// you can import sample data from "seed.json"
```

- matched, so the tag was rewritten to `<script type="module">`. Module scope
  hid `addItem` from the document, `try{window.addItem = addItem}` threw and was
  swallowed, and every `onclick="addItem()"` died with
  `ReferenceError: addItem is not defined`. The page still painted, which is why
  it was reported as "a picture of an app with broken JavaScript".

Nine of the ten realistic patterns that used to be misclassified are now
correct. The fix is a real lexer (`lib/services/js_lexer.dart`), not another
regex: comments are not tokens, and string, template and regex literals are
single opaque tokens. `stripExports` is token-driven too, so `/export/` inside a
regex literal is no longer treated as a keyword.

**Proof, on the old code** (`tools/e2e/fixtures/08-import-comment.html`):

```
FAIL 08-import-comment  [p:text=145 c=1]
  flow apk: FAIL items 0 -> 0 (""), global addItem=undefined
  apk error: Uncaught [ReferenceError: addItem is not defined]
```

After the fix: `items 0 -> 1`, `global addItem=function`.

### "Fix with AI" was blind and unchecked

- It sent **only `widget.htmlContent`**. For a multi-file project the broken
  JavaScript is in `js/app.js`, so the model was asked to fix a file it could
  not see. `ProjectRepair.buildMessage` now sends the complete project with
  filenames, the exact error, the file and line it came from, and the user's
  original request.
- It applied whatever came back. `RepairValidator` now refuses a repair that is
  unchanged, empty, drops a project file, removes an element the app looks up,
  loses persistence, still calls the undefined function, adds module syntax, or
  returns a fraction of the app.
- It accepted a cut-off answer. Repairs now run through `GenerationEngine`, so
  a truncated response is completed or rejected, never applied.
- The embedded result had **no Fix button at all**: the banner existed, the
  action did not, and `onHtmlFixed` was `null`. It now has one, wired to
  `onProjectFixed`, so the repaired document and its files become the build
  input instead of only changing the screen.
- The repair is verified **before** it is adopted: the candidate runs in the
  preview, and a repair that still throws is reverted with the reason shown.

### Prompt: the `import` contradiction

The system prompt ordered data import/export features *and* forbade the words
`import` and `export` anywhere. It now forbids ES **module statements** only and
says explicitly that `importRecords()`, a button labelled "Import" and a comment
about importing a backup are expected code.

### Tests

- `test/script_sanitizer_regression_test.dart` - 40 assertions over comments,
  strings, template literals, regex literals, real imports/exports, inline
  handlers and multi-file projects.
- `test/project_repair_test.dart` - payload contents, error-location parsing and
  every validator rejection/acceptance rule.
- `tools/e2e/fixtures/08-import-comment.html` + a flow that clicks the inline
  handler and asserts the list grew and `window.addItem` exists.
- `tool/dart_checks/script_lexer_check.dart` (49) and
  `tool/dart_checks/project_repair_check.dart` (37) for environments without
  Flutter.
- `tools/check_phase6.py` now fails if the raw-text import/export regexes, or
  the entry-only repair payload, ever come back.

## [0.9.24] - 2026-12-11

Generation could fail *after* producing a perfectly good app, and the builder
screen showed a developer console instead of a builder. Both are fixed, and the
pipeline no longer silently replaces the user's request with Applix's template.

### The P0: "the AI was interrupted halfway"

A complete answer was misclassified as cut off, and the recovery path then
corrupted it.

- `DocumentCompletion.isIncomplete` classified the answer **before** removing a
  wrapping markdown fence, and required the very last characters to be `</html>`.
  A finished document returned as ```` ```html ... ``` ````, or followed by
  "Let me know if you'd like changes", was therefore "truncated". It also counted
  `<script` inside JavaScript string literals, so `var s = "<script>";` made a
  complete app look unfinished.
- The engine then spent its whole continuation budget asking a model to continue
  a document that was already finished, **spliced the reply into the HTML**
  (`...</html> The document is already complete.`), and finally threw *"the AI
  output was cut off before the app was finished"* - so a good app was refused.
- The inverse also existed: a fenced multi-file JSON project cut off inside a CSS
  block was reported **complete**, because JSON was only recognised when the HTML
  fragment inside it happened to contain both `<html` and `<body`.

Now: the fence is stripped before classification, the answer shape decides
(`answerKind.html` / `.json` / `.other`), trailing prose after `</html>` is
tolerated, `<script>`/`<style>` balance is scanned tag-by-tag so string literals
cannot unbalance it, and a refusal (`"The document is already complete."`) is
never stitched into a document.

### Nothing already generated is thrown away

`GenerationEngine` used to let an exception during a continuation escape, losing
every character produced so far. It now returns the accumulated text with a
`GenerationFailure` (`network`, `timeout`, `malformed`, `refusal`,
`budgetExhausted`, `cancelled`), records `finishReason`/`usage`/call count, and
stops on user cancellation instead of starting another request. `create_screen`
keeps the partial output and offers **Recover partial** instead of discarding it.

### Provider handling

- Output ceiling is per provider (`ProviderLimits`): 16000 for Anthropic and
  OpenRouter, 8000 for OpenAI-compatible servers, overridable.
- A server that rejects `max_tokens` with HTTP 400/422 is retried once at 4096
  instead of failing before any text was produced.
- `finish_reason`/`stop_reason` now also recognises `model_context_window_exceeded`
  and `max_tokens_exceeded`; token usage is recorded for diagnostics.

### The builder screen

- New `GenerationLogPanel`: one collapsed row ("Technical details · N events ·
  X KB") holding the provider trace, stage events, audit decisions and the whole
  generated document. Collapsed by default, **never opened by a new event**,
  height-capped at ~a third of the screen, collapsed again with one tap.
- The generation status, project name, elapsed time and Cancel stay visible; the
  error card is a complete sentence (no ellipsis) with **Details**, **Recover
  partial** and **Retry**.
- The AI conversation starts collapsed, and the composed request (tens of
  kilobytes of contract, CSS and plan) is summarised as `Generation request ·
  N KB · N lines` with a Copy button instead of being printed into the chat.

### The user's request is the source of truth

- `PromptBuilder.buildRequest` used to send the design contract, the style preset
  CSS and the plan **before** the request, and closed with *"Apply every technical
  requirement from the instructions above"*. The request is now first, verbatim,
  labelled authoritative, and the contract is explicitly subordinate.
- `AppPlan.toPromptBlock` no longer calls itself a "binding spec"; the planner
  prompt no longer caps the app at 1-5 screens and no longer demands a chart from
  every app; the plan is an expansion of the request.
- `system_prompt.md` told the model to *"keep the reference's shape and replace
  the domain"*, called the `APP PLAN` block a *binding spec*, and required a
  multi-file project whenever there is more than one screen (contradicting its own
  "deliberate, not automatic" rule). All three fixed: the reference teaches
  techniques, the plan is a derived expansion that never outranks the request, and
  splitting follows the code.
- `FunctionalityAudit.buildRepairMessage` and `UiAuditor.buildPolishMessage` no
  longer force a dashboard, a chart, CRUD and a settings screen onto every app,
  and both now receive the original request. They previously rewrote apps from a
  list of audit findings with no idea what the user asked for.
- New `UserRequirements`: extracts the explicit requirements of the prompt,
  checks them against the final document, and drives one **targeted** repair that
  names only what is missing and forbids removing what works.

### Tests

- `tool/dart_checks/generation_engine_check.dart`: 63 assertions covering every
  provider termination shape, repeated continuations, network failure, timeout,
  malformed answers, refusals, the continuation limit, cancellation and
  duplicate-merge across boundaries.
- `tool/dart_checks/user_requirements_check.dart`: 18 assertions, including a
  removed feature being detected and an implemented one not being reported.
- `test/generation_log_panel_test.dart` and
  `test/generation_pipeline_fidelity_test.dart`: the panel is collapsed by
  default, new events do not expand it, and the prompt keeps the user's words.

### 0.9.21 and 0.9.22 were never published

Two CI compile errors were caught before any APK was produced, so neither tag
released anything. 0.9.21 referenced `FunctionalityIssue.rule` instead of
`.code`; 0.9.22 dropped `AiService.contentFromMessage` while the provider calls
were being rewritten (the analyzer and `flutter test` both failed). The tags are
kept for history; 0.9.23 published fine but still carried the "binding spec"
wording in the system prompt, which 0.9.24 removes.

## [0.9.20] - 2026-12-04

A generated app could render perfectly and do nothing. This release makes that
impossible to ship: the pipeline now has a functional gate, an unfinished answer
is no longer treated as an app, and the model is told in the strongest terms
that a picture is not an application.

### Why 0.9.19 could ship a mockup

Every gate in the pipeline asked the same question - *did the app paint without
throwing?* A static mockup answers yes, with a perfect score. Proven with the
production transform: a generated document with no JavaScript of its own, five
controls and no handler anywhere produced `ok: true`, zero errors and 5 dead
controls, and the quality benchmark called it a 70/100 "prototype". The click
never happened, so nothing noticed.

Three things made the static shape the *likeliest* outcome rather than an edge
case:

1. The boot contract tells the model to put the whole interface in the markup
   first, so the JavaScript is always the last thing written and the first thing
   lost when the output ceiling is reached.
2. An answer that was still cut off after three continuation attempts was kept
   "because it is better than nothing" and built. What survives a cut is exactly
   the finished-looking layout with no behaviour.
3. No gate executed a single interaction, so a button that did nothing and a
   button that worked were indistinguishable to the pipeline.

### Added
- **`FunctionalityAudit`** (`lib/services/functionality_audit.dart`): a
  deterministic, pure-Dart audit that asks whether the app can be *used*.
  Blocking rules are the shapes that cannot possibly work: `no-behavior` (no
  application JavaScript), `dead-controls` (controls, no handler at all),
  `empty-handlers` (every handler is an empty body or `return false`),
  `image-interface` (the screen is a picture) and `missing-script` (a script the
  project does not contain). `no-persistence` is advisory: an app may store its
  records in the device calendar, SQLite or a server.
- **Build gate**: `_doBuild` refuses to package an app with a blocking finding
  and offers a one-tap AI repair; it never offers "build anyway". The web-wrapper
  path is exempt because it is a redirect to a site, not an app.
- **`_repairFunctionality`**: when a generation renders but cannot be used, the
  model is asked for the behaviour only, and the result is adopted only if it
  removes a blocking finding. It runs before the UI polish so a cosmetic rewrite
  cannot preserve the mockup.
- **Runtime interaction probe**: the preview now clicks up to five controls and
  counts DOM mutations. A report where every click did nothing is fatal
  (`RuntimeReport.inert`), except for hardware apps whose buttons answer through
  a bridge. The runtime probe check harness covers it.
- **Executed regression test** (`tools/e2e/functional-gate.js`): submits a real
  static mockup and an image-as-interface through the whole pipeline, asserts the
  gate rejects both, that the packaged bytes are still rejected once the runtime
  guard and kit are injected, and that a real app responds to its controls. It
  fails if any of that stops being true (verified by breaking the fix).
- **`flutter test` coverage** (`test/functionality_audit_test.dart`) including
  the no-false-positive cases, and a local `dart run` mirror in
  `tool/dart_checks/`.
- **Inventory Management starter** (`assets/starters/inventory.html`) with
  dashboard valuation, low-stock KPIs, a category chart, search, filter, sort,
  full CRUD behind validation and a confirm dialog, theme switch and
  persistence - plus a 30-assertion functional flow in `tools/e2e/flows.js`.
- The quality benchmark scores an `interactive` criterion by *clicking* the
  app, and it is a core requirement: a page whose controls do nothing is now
  graded `static mockup` and can never be `usable`.

### Changed
- **A cut-off answer is never built.** `_generateDocument` throws instead of
  returning the partial text; the user gets an actionable message and nothing is
  packaged.
- The polish pass may no longer replace a working app with a non-functional one.
- The system prompt and `SPEC.md` gained the "A picture is not an app" rules, a
  five-question self-check before answering, and the exact prohibitions the
  build gate enforces.
- `tools/e2e/harness.js` gained `--interact`, which clicks visible controls and
  reports `{clicked, mutated, responded, bridgeCalls}`.
- `tools/check_phase6.py` fails if the gate, the repair pass or the prompt rules
  are removed, so CI covers the new contract.

### Fixed
- Generated apps that rendered but could not be interacted with.
- Silent acceptance of truncated generations.
- A composite image or screenshot could be treated as a finished application.

## [0.9.19] - 2026-12-03

Fixes what 0.9.18 got wrong on CI; the release run for 0.9.18 failed before
producing an artifact, so no 0.9.18 APK was ever published.

### Fixed
- **Deterministic repairs no longer touch fragments.** `DocumentRepair.apply()`
  returned a `<head>`-wrapped document for any input, which rewrote partial
  documents the parse layer legitimately passes to the sanitizer (three
  `AppProject.parseModelOutput` tests caught it). Repairs now require a real
  document (`<!doctype`, `<html`); a fragment is returned byte-for-byte.
- The starter-set test asserted an exact count of nine and failed once
  `reference.html` was added; it now guards against the set shrinking and
  asserts the reference starter is shipped.
- The pure-Dart checks moved from `test/` to `tool/dart_checks/`. `flutter test`
  collects everything matching `test/**/*_test.dart` and fails a suite that has
  no `test()` calls, so keeping them there broke CI; they still run with plain
  `dart run` (see `tools/quality/run_dart_checks.sh`).

## [0.9.18] - 2026-12-03

Generated apps were technically working but read as prototypes rather than
applications. The cause was not the model being asked the wrong thing: the
pipeline was throwing away its own quality work, silently shipping answers the
provider had cut off at the output-token ceiling, and the structural example at
the end of every prompt was a toy skeleton.

### Fixed
- **A cut-off answer is no longer shipped as an app.** Every provider call has a
  `max_tokens` ceiling (16k). A professional app is easily longer, and the API
  then returns a *valid* answer that stops mid-statement - the old pipeline
  accepted it, and the installed app died with
  `SyntaxError: Unexpected end of input`. `AiService` now returns the provider's
  `stop_reason` / `finish_reason`, `DocumentCompletion` decides whether a
  document is actually finished (closing `</html>`, balanced script/style tags,
  balanced JSON braces outside strings), and `GenerationEngine` asks for the
  exact continuation and stitches it back on - overlap-safe, bounded to three
  continuations. Every whole-document call in `create_screen` (first pass,
  retry, follow-up, bridge repair, UI polish) goes through it. If the app is
  still incomplete afterwards, the user is told instead of being shown a
  half-written app as if it were finished.
- **The UI polish never reached the app.** Bridge repair and polish ran in the
  background and then waited behind an "Apply" button nobody pressed, so every
  built app stayed the raw first pass. The improved version is now adopted
  automatically when the user has not started editing in the meantime.
- **Structural improvements were discarded by the polish gate.** A rewrite was
  only accepted when it fixed more audit rules, so one that added navigation or
  persistence but left a cosmetic rule was thrown away. The gate now also
  accepts a rewrite that keeps the rules and gains real structure
  (`UiAuditor.structureScore`).
- **The prompt's structural example was a toy.** It ended with
  `<div id="app"></div>` and a `/* render here */` comment; models copied it and
  produced one-screen pages. It is now a complete working app with navigation, a
  validated sheet, search, delete confirmation, a chart, a theme switch and
  persistence (`assets/starters/reference.html`), kept byte-identical to the
  prompt by `tools/check_starter_template.py`.
- **Generated apps had no navigation primitive.** The kit could draw a tab bar
  and a bottom nav but not switch screens, so hand-rolled switching was the norm
  (0 of the 59 built-in demos had any). Added `mountScreens()` plus
  `.ax-screen` styles: `<section class="ax-screen" data-screen="id">` inside one
  root, `show(id)` makes exactly one visible, unknown ids are ignored.
- **Four common defects are now repaired deterministically** before any model
  polish: a missing `applix-ui.js` tag when the app calls kit helpers (the
  `ReferenceError` that freezes the first render), a missing
  `viewport-fit=cover`/`user-scalable=no`, a missing `theme-color`, and a root
  without full height. `DocumentRepair.apply()` runs inside
  `ScriptSanitizer.normalize`, the one path the preview, the runtime probe and
  the APK all share.
- The manual/linked prompt still told the model to poll for the bridge and that
  `fetch()` fails from `file://` - both stale since 0.9.16.
  `tools/check_runtime_guard.py` now fails if either claims return.

### Added
- `tools/quality/benchmark.js`: a 10-point rubric (navigation, dashboard, chart,
  list, empty state, form, persistence, search, theme, renders clean) that runs
  every candidate through the real pipeline, with six *core* requirements a
  business app cannot miss. `tools/quality/extract_demos.py` pulls the 59
  built-in demos out of `AppGenerator.kt` for measurement. `docs/QUALITY.md`
  explains the rubric and the baseline.
- `tools/e2e/kit-screens.js` pins the screen router, negative-tested against the
  previous kit.
- Dart unit tests that run without Flutter (`dart run`):
  `tool/dart_checks/document_completion_check.dart`,
  `generation_engine_check.dart`, `document_repair_check.dart` - placed outside
  `test/` so `flutter test` does not try to collect them.

### Measured
- Built-in demo corpus (20-app sample, through the real pipeline): **71.5/100,
  0 usable, all "prototype"** - every one missing navigation, a form and
  persistence.
- The new reference app: **100/100**, and it passes a full functional flow in
  both preview and APK mode (navigation, validation, add, search, empty state,
  theme, persistence across restart).

## [0.9.17] - 2026-12-02

A generated Expense Tracker failed in real use with
`Uncaught ReferenceError: closeAllSheets is not defined`, and the error came from
the UI kit itself: the kit owned the sheet markup but never offered a way to
close more than one sheet, so models wrote the obvious helper name and the click
handler died. Two further defects turned that one missing function into a frozen
screen.

### Fixed
- **`closeAllSheets()` did not exist.** The kit shipped `openSheet()` (which
  returns a single `close`) and nothing else, while generated apps routinely need
  to dismiss every layer - after a save, when switching screens, from a "Close"
  action. The call was a `ReferenceError`, which meant the sheet never closed and
  the app looked frozen. The kit now exports `closeAllSheets()` (returns the
  number closed, fires each `onClose` exactly once, newest sheet first) and
  `hasOpenSheet()`. It also sweeps `.ax-sheet-backdrop` nodes the kit did not
  create, so hand-written overlays close too.
- **A throwing sheet action left the overlay on screen.** The action handler ran
  `onClick()` and then `close()`; if the handler threw, `close()` never ran and
  the sheet covered the app forever. It now runs in `try/finally`: the sheet
  always closes and the error is surfaced with `showError()`, never swallowed.
- **`closeAllSheets()` counted closed sheets twice.** `close()` now marks the
  backdrop `data-ax-closing`, so the foreign-overlay sweep skips nodes that are
  already animating out. `hasOpenSheet()` ignores those nodes instead of
  reporting a closing sheet as open.
- **A sheet closed before its first animation frame came back.** The entrance
  frame now checks the sheet's closed flag before adding `--show`, so a fast
  close cannot leave a visible overlay behind.
- **Nothing validated generated JavaScript for invented helpers.** `UiAuditor`
  now reports `undefined-helper` for calls to names that only look like kit
  helpers (`closeSheets`, `showModal`, `closeAll`, ...) and `kit-not-loaded` when
  an app calls a kit global without loading `applix-ui.js`. Both feed the
  existing polish pass, so the model fixes the code instead of shipping it.

### Added
- **A runtime safety net for apps that do not load the kit.** The runtime guard
  now installs a real `closeAllSheets()` / `hasOpenSheet()` implementation over
  the DOM when the kit has not provided one. It is a working implementation, not
  a stub, it steps aside when the kit loads, and it stays narrow: every other
  undefined function still throws and is reported.
- `tools/e2e/kit-sheets.js` - loads `applix-ui.js` on its own and fails if the
  kit stops exporting the overlay API or if a throwing action leaves a sheet
  open. Run against the pre-0.9.17 kit with `APPLIX_KIT=<file>`: it fails six
  assertions. `run-all.js` runs it first, so CI covers it.
- `tools/e2e/fixtures/09-sheets-no-kit.html` - an app with hand-written overlay
  markup and no kit, pinning the guard fallback in preview and APK mode.
- **New starter: Expense Tracker.** Budget, categories, search, donut chart,
  light/dark mode and native-backed persistence, built from the kit. It is the
  regression app for this release: its Save action calls `closeAllSheets()`, and
  `tools/e2e/flows.js` drives it through Save, Escape, backdrop tap, settings,
  theme and search in both preview and APK mode, then restarts it to prove the
  saved expense survived.

### Changed
- The system prompt documents the exact overlay API and says plainly that a
  function not in the list does not exist; the kit's export list, the prompt and
  `UiAuditor.kitApi` are now checked against each other by
  `tools/check_ui_kit.py`.
- `tools/e2e/harness.js` awaits async flows, so a test can observe the 240 ms
  sheet close animation instead of guessing from a synchronous snapshot. Before
  this, the flow above reported success even when the sheet never closed.

## [0.9.16] - 2026-12-02

This release finishes the black-screen work. 0.9.15 made the bridge available
before the first script, which fixed one cause. It did not fix the outcome: the
failure card introduced in that release is a child of `<body>`, so any app whose
body (or app root) is left invisible by CSS hid the diagnostic as well - the user
saw a completely black screen, and nothing anywhere reported it.

### Fixed
- **The failure card could be invisible, which is the same black screen.** It is
  now attached to `<html>` instead of `<body>`, and every one of its properties is
  `!important`, so an `opacity: 0` / `visibility: hidden` / `display: none` body
  can no longer hide the only thing that explains the failure.
- **A screen hidden only by CSS is now rescued instead of reported.** Generated
  layouts that start at `opacity: 0` and are revealed by script stay invisible
  forever when that script throws. The runtime guard now clears that invisibility
  on the body/`<html>` chain **and** on the app root (`#app`, `#root`, `main`,
  `.ax-page`) - but only when doing so actually reveals content the app already
  built, and it records why in `__applixRuntime.errors`. The user sees the app
  instead of a diagnostic about the app.
- **The watchdog gave up after three seconds.** It checked visibility twice
  (at 1s and 3s) and never again, so an app that painted at 5s kept the failure
  card on top of a working screen forever. It now polls until the app is visible
  and removes the card the moment content appears, driven by a `MutationObserver`
  as well as a timer, then stops touching the DOM.
- **Web storage that throws killed the app before the first paint.**
  `localStorage` / `sessionStorage` raise a `SecurityError` on an opaque origin
  and when storage is disabled; a model that calls `localStorage.getItem()` on its
  first line died there. The guard installs a working stand-in backed by the
  native storage bridge, so the call succeeds and the data still survives a
  restart.
- **A failed `<script src>` was reported as "Script error" with no source.**
  Failed script/iframe/embed loads are now recorded with their URL, so a missing
  asset is diagnosable instead of a shrug.
- **The committed shell templates were stale by two days** - and that is a real
  black-screen cause for any build that did not go through CI. `assets/
  shell_template.apk` and `shell_template_web.apk` were built on 2026-10-19, but
  the shells were switched to the secure `WebViewAssetLoader` origin on
  2026-10-21. The shipped binaries therefore served the app from
  `file:///android_asset/app/index.html`, an opaque origin where ES modules, the
  same-origin `fetch()` used by multi-file projects, IndexedDB and `localStorage`
  all fail - while the preview, which runs on a loopback HTTP origin, kept
  working. Both templates are rebuilt from the current source and committed.
- **`tools/check_asset_loader.py` only ever checked the source.** It now reads
  the `classes.dex` of both committed templates and fails when they do not carry
  the secure origin, or when they still contain the legacy `file://` app URL. The
  source/binary drift that caused the stale templates cannot pass unnoticed
  again.

### Changed
- **The system prompt described a runtime that does not exist.** It told the model
  that generated apps load from `file://` and that `fetch` therefore cannot work
  at all, so apps avoided perfectly good same-origin loading; it also kept the
  old "wait for bridge init" rule, which is precisely the pattern that produced
  black screens. The prompt (and `SPEC.md`) now describe the real secure origin,
  distinguish same-origin from cross-origin requests, and say plainly that
  `iappyx` exists before the first script and must never be waited for.
- `tools/check_phase6.py` now runs `tools/check_runtime_guard.py`, so the guard
  contract is enforced by the `check_*.py` family CI already executes.

### Added
- `tools/e2e/black-screen-cases.js` - 14 assertions with exact timing for the
  five failure shapes above (hidden `#app`, hidden body, nothing rendered at all,
  a late paint, storage that throws). Run it against an older guard with
  `APPLIX_GUARD=<file>`: the 0.9.15 guard fails 11 of the 14.
- `tools/e2e/fixtures/06-invisible-body.html` and `07-invisible-root.html`, plus
  a `rescued` expectation in `tools/e2e/run-all.js`: a fixture that is hidden by
  CSS must render its real content, not a card and not a blank screen.

## [0.9.15] - 2026-12-02

### Fixed
- **Black screen on generated apps (P0).** `window.iappyx` was created by
  `ShellActivity.onPageFinished`, i.e. *after* the document's `load` event. Any app
  that touched the bridge at startup - which is what the system prompt asks for -
  died with `ReferenceError: iappyx is not defined` before rendering, and the user
  got a black screen that worked in the preview. The bundled starter
  `assets/starters/counter.html` reproduced it: it read `iappyx.load('count')` on
  its first line, so the counter was dead in every installed APK.
  A new shipped script, `assets/applix-runtime.js`, is injected as the **first**
  script of every document by both the packager (`AppGenerator`) and the preview
  (`PreviewScreen`), so the bridge object exists before the first line of app
  code, in both environments. Startup is deterministic; nothing waits or polls.
- **Silent failures.** The same runtime records uncaught errors, unhandled
  rejections and `console.error` into `window.__applixRuntime`, and shows a
  readable "The app did not start" card with the real message when nothing on
  screen is visible after the page settles. It removes itself if the app
  recovers, and stays out of the way while the app is drawing.
- **Black-on-black and `opacity: 0` screens** are detected as black screens: the
  guard checks layout, collapsed ancestors and text/background contrast, not just
  whether the DOM is empty.
- **A false "This screen came back empty" card** was injected into every app whose
  markup is built by JavaScript (an empty `#app` plus a script). The static pass
  now leaves those documents alone and lets the runtime report a real failure
  instead of painting a wrong claim into a working app.
- **The `<head>` injection point** for the UI kit and the guard is found from the
  `<head ...>` tag itself. `html.indexOf('>')` landed on the end of the
  `<!DOCTYPE>` declaration for any document written as `<head lang="en">`, and put
  both blocks in front of `<html>`.

### Changed
- The runtime guard, the UI kit injection and the preview now run from single
  sources (`assets/applix-runtime.js`, `lib/services/ui_kit_document.dart`); the
  duplicated inline copies in Kotlin and Dart are gone.
- **Prompt and SPEC:** the bridge is documented as available before the first
  script; the `_initBridge` polling pattern is removed and a single try/catch
  startup block replaces it.
- `UiAuditor` flags a first paint that is only an empty container (`first-paint`),
  the shape that produces black screens, so the polish pass fixes it.

### Added
- `tools/e2e/` - a runtime harness that prepares a document with the production
  transforms and executes it in jsdom in both execution models (preview and
  installed APK), with end-to-end flows for controls, navigation, persistence,
  charts and bridge use, plus deliberately broken fixtures that must report an
  error instead of leaving a black screen.
- `tools/check_runtime_guard.py` - fails if the preview, the packager and the
  shipped guard drift apart.

### Release engineering
- **The release identity is pinned in the repository.**
  `tools/release_identity.py` holds the official certificate SHA-256
  (`4B:C6:96:17:...:A8:34`) and `tools/verify_apk.py` checks any APK against it
  with `apksigner` and `aapt`: the certificate must match, the `applicationId`
  must be unchanged, the APK must carry a valid v2 signature and it must not be
  signed with the Android debug key.
- **`docs/RELEASING.md`** now documents the real procedure, the certificate and
  why it must never be replaced, and `AGENTS.md` records the permanent rules for
  whoever works on this project next: every completed task ends in a new signed,
  verified, downloadable APK whose `versionCode` is higher than the last one.

## [0.9.14] - 2026-10-22

### Changed
- **Visible content check (Option C).** Every generated document is checked on
  preview and build. A root container (`html`, `body`, `main`, `#app`, `#root`)
  styled with `display: none` becomes `display: block`. A `<body>` with no
  visible text and no controls gets a visible card that says the screen came
  back empty, instead of a black screen. Fragments without a body are only
  checked for the hidden-root rule.
- **Review of web-to-app (Option B).** Its WebView setup (dark mode, cosmetic
  filters, scroll memory, image repair) does not solve empty generated screens.
  Its local-vs-file load decision matches the loopback server already used here,
  so nothing was copied from it.

## [0.9.13] - 2026-10-22

### Changed
- **Visibility guard for generated apps.** Every generated document gets a
  small stylesheet that makes the page fill the screen and keeps `body`, `#app`,
  `#root`, `main` and `.ax-page` at `opacity: 1` and `visibility: visible`. It
  does not touch `display` or colors, so an app's own layout is unchanged.
- **Prompt.** The main container must have a full-height flex layout, the first
  paint must already show the top bar, title and controls, and text contrast must
  be readable. SPEC.md stays identical.

## [0.9.12] - 2026-10-22

### Fixed
- **`ReferenceError: openAddForm is not defined`.** Functions called from
  inline handlers (`onclick="openAddForm()"`) are now bound to `window` after
  the document's scripts. A name that only exists inside a closure is skipped
  safely; the prompt tells the model to declare such functions at top level or
  assign them to `window`, or to use `addEventListener`. SPEC.md stays identical.

## [0.9.11] - 2026-10-22

### Fixed
- **`applix-ui.js` no longer contains `export`.** The UI kit was an ES module
  that the apps load as a plain `<script src>`, so the browser failed at its
  first `export` (`Unexpected token 'export'`) on both the preview and the
  installed APK. The kit is now a classic script: the helpers are declared as
  plain functions and exposed as globals (`window.AppliX` and `window.<name>`).
  The file contains no `export` word at all.
- Kit checks (`tools/check_ui_kit.py`, `tools/check_phase5.py`) and the kit test
  now verify the classic form and fail if `export` returns.
- The prompt no longer tells the model to `import` the kit; it loads it with
  `<script src="applix-ui.js"></script>`. SPEC.md stays identical.

## [0.9.10] - 2026-10-22

### Fixed
- **`Unexpected token 'export'` still reached the preview.** The kit
  `applix-ui.js` is a module, and a classic `<script src="applix-ui.js">`
  parsed it and failed on its first `export`. The kit was added after the
  sanitizer ran, so it was never seen. The sanitizer now runs on the exact
  HTML served to the WebView (kit included) and on every build before
  packaging (kit included).
- **Scanner instead of regex.** `export` is removed by a literal-aware scanner
  (strings, template literals and comments are skipped), in any position.
  `export default`, `export { ... }`, `export * from` and declarations are all
  handled. A classic `src` that points at a module becomes `type="module"` and
  gets a glue module that exposes its exports on `window`.
- **Prompt, zero tolerance.** The model must not write `export` or `import`
  anywhere. The kit is loaded with `<script src="applix-ui.js"></script>` and
  its helpers are globals. SPEC.md stays identical.
- **Test.** A "Notes" fixture with `export` helpers, `export default` and
  `export { ... }` is normalized and checked: no `export` word remains in any
  classic script, handlers stay global.

## [0.9.9] - 2026-10-22

### Fixed
- **`Uncaught SyntaxError: Unexpected token 'export'`.** Generated apps whose
  classic `<script>` (or a file loaded without `type="module"`) contained ES
  module syntax failed to parse, so no button worked. A script normalizer now
  runs on every model answer and on every preview load: `export` keywords are
  removed from classic scripts (declarations stay global), and a script that
  uses `import` is switched to `type="module"`.
- **Prompt.** Plain `<script>` tags must not contain `export` or `import`; the
  boot contract says so explicitly. SPEC.md stays identical.

## [0.9.8] - 2026-10-22

### Fixed
- **Blank preview for generated apps.** The preview served the document from
  the loopback origin but not the UI kit module, so `import ... from
  './applix-ui.js'` returned 404, the module failed and the screen stayed on
  the static heading. The kit JS and CSS are now served next to the document
  (project files still win).
- **Boot guard.** Every built app and every preview gets a guard that reports
  uncaught errors and unhandled rejections to the console and, when the body
  stays empty, shows "The app failed to start" with a Reload button instead of
  a blank screen.
- **Fix with AI** is offered for runtime errors (ReferenceError, TypeError,
  failed module loads, boot errors), not only syntax errors.
- **Prompt.** New mandatory boot contract: real markup on first paint, sync
  render at the end of body, startup wrapped in try/catch with a visible
  error, calendars render a real month grid. SPEC.md stays identical.

## [0.9.7] - 2026-10-22

### Fixed
- **Preview loads again (net::ERR_CONNECTION_REFUSED).** The preview used a
  fake `https://app-<hash>.localhost/` base URL, so relative requests (UI kit
  script, styles, project files) went to the network and were refused,
  leaving the preview blank. The app is now served from a real loopback HTTP
  server (127.0.0.1, ephemeral port) that returns the prepared document and
  the project's files with correct content types. Everything renders offline.
- **Subresource failures no longer mask a rendered preview.** A web resource
  error only replaces the preview while the document has not loaded; a page
  that rendered keeps showing, and errors stay in the console.
- **Stuck loading has an exit.** If the document does not finish loading in
  8 seconds, the preview shows the reason and a Retry button instead of an
  endless spinner.

## [0.9.6] - 2026-10-22

### Fixed
- **No more dead screen during generation.** The form now shows a live
  progress card with the pipeline stage and a Cancel button while the AI is
  working, instead of freezing the Generate button silently.
- **Preview hardening.** The WebView gets an explicit themed background and a
  loading indicator; if the main frame fails to load, a visible error card
  with the reason and a Retry button replaces the black area.
- **Edit Code is developer-only.** The "Edit Code" entry in Advanced Settings
  is hidden unless developer mode is on, like the result-screen Code tab.

## [0.9.5] - 2026-10-22

### Changed
- **UI Kit gained `showError`.** Generated apps can show failed actions as a
  red-toned toast; `toast` accepts an optional `tone` ('error' | 'success').
  The prompt now documents `showError` in the import list, so generated code
  stops calling a helper that does not exist.
- **System prompt: offline first.** External CDN libraries are the exception,
  not the default: the kit, the bridge and plain JavaScript cover charts,
  icons, dialogs, forms and storage. CDN use requires a pinned version and a
  clear "requires internet on first launch" failure path.
- **System prompt: micro-interactions.** `stagger()` for appearing lists,
  haptic + toast for success and failure, and an explicit rule that only
  helpers present in the import list may be called.
- **Hidden developer mode.** Three taps on the version row in Settings > About
  toggle the read-only Code tab on the result screen. Off by default.

## [0.9.4] - 2026-10-21

### Changed
- **Generated code is no longer shown to users.** The result screen is now only
  the live Preview with one action bar. The Code tab is hidden unless developer
  mode is enabled (`showDeveloperCode`). The manual "Paste the AI response" box
  stays collapsed after a successful generation.
- **Real generation stages instead of a bare timer.** The overlay shows the
  pipeline stage ("Kreiranje strukture...", "Stilizovanje i interakcije...",
  "Spremanje i provjera...") while the app is generated in the background.
- **System prompt forbids demo apps.** Placeholders, "coming soon" text, dead
  controls, and non-computed results are prohibited. Search, filter, sort,
  export/import, and restore-after-restart are required where the domain needs
  them. `SPEC.md` is kept identical to the prompt.

## [0.9.3] - 2026-10-21

### Fixed
- **Multi-file project answers with raw line breaks now parse.** Models often
  put literal newlines or tabs inside JSON strings. That is invalid JSON, and
  the parser used to fall back to the raw response, which produced a broken
  app. Control characters inside strings are now escaped before decoding.
  Valid JSON is unchanged.

## [0.9.2] - 2026-10-21

### Fixed
- **Generation no longer rejects answers without `</html>`.** When the model
  omits the closing tag (hit output limit, stream ended early), the parser now
  salvages the usable HTML document instead of returning an empty string and
  failing the whole generation. Pure prose with no markup is still rejected.
- **`finish_reason: length` no longer throws.** Provider responses cut off at
  the token limit are passed to the parser (which salvages) instead of raising
  `AiTruncatedException` and aborting generation outright.
- **System prompt now explicitly requires every HTML file to end with
  `</html>`**, reducing how often truncation happens at the source.

## [0.9.1] - 2026-10-21

### Changed
- **Preview-first generation.** The first complete app is shown as soon as the
  model returns it. Bridge repair and UI polish run in the background and are
  applied only when the user taps Apply, instead of blocking the first result
  behind up to four LLM calls.
- **Cancel and elapsed time.** The generating overlay now shows a live timer and
  a Cancel action, both on the form indicator and over the result preview.
- **Preview parity.** Relative stylesheet/script references, query/hash
  suffixes and relative ES-module imports are rewritten (modules to data: URLs)
  so a multi-file app previews exactly as it installs. The preview uses a
  per-app origin instead of a shared `https://localhost/`.
- The Preview action reads the in-memory project files, so "Use This" edits are
  previewed instead of stale files from disk.

### Fixed
- Truncated model answers (`finish_reason`/`stop_reason` `length`) are reported
  as a real error instead of being silently shipped as a finished app.
- JSON repair is strict-first and string-aware: commas and quotes inside CSS/JS
  strings are no longer altered, smart quotes are repaired only as delimiters,
  and a non-string `entry` no longer throws.
- The runtime probe treats module-resolution and `net::ERR_FILE_NOT_FOUND`
  failures as fatal instead of ignoring them as preview-only noise.
- `UiAuditor` reads `<meta>` tags independent of attribute order and quoting,
  removing false positives.
- Console messages arriving after the preview is disposed no longer call
  `setState`.
- The AI preview fix extracts fenced HTML from the reply.

### Security
- WebView file access is disabled and the `file://` fallback removed in both
  shells and in background tasks.
- External pages can no longer load inside the app WebView (which would expose
  the JavaScript bridge): main-frame navigations open in the system browser and
  external frames are blocked.
- Safe-area padding has one source: insets are published only in edge-to-edge
  mode, and the UI Kit plus every starter reset the default body margin.

## [0.9.0] - 2026-10-21

### Added
- **Preview-first result screen.** After generation the app opens on a live
  Preview tab. Raw code lives behind a second tab and is never shown by default.
- **Fixed action bar.** Preview, Build APK and Regenerate stay pinned to the
  bottom of the screen while the preview or code scrolls.
- **Generation retry and patch fallback.** An empty model reply is retried once
  with an explicit output instruction. A failed targeted patch now falls back to
  the full app in the same reply, then to one full-app retry, instead of stop-
  ping with an error. Generation failures show the real reason plus Retry.
- **Tolerant parsing.** BOM/zero-width cleanup, fenced and bare project JSON,
  smart quotes and trailing commas are accepted; prose after `</html>` is cut.
- **Preview parity.** The inline preview loads the project's real CSS/JS files,
  and reloads when code or project files change.
- UI tests for Preview-first ordering, hidden code, pinned actions and disabled
  actions while generating, plus parsing tests for fenced/prose JSON and HTML.

### Changed
- The AI polish and bridge-repair passes only replace the app when the audit
  result actually improves, so a rewrite cannot make working UI worse.

### Fixed
- The preview's Generate button no longer lands below the code editor on small
  screens; the result screen is a single scroll-free column with fixed actions.

## [0.8.0] - 2026-10-21

### Added
- **Automatic runtime QA (Phase 6).** Every generation now boots in a hidden
  WebView with the real bridge shim and UI kit. The probe captures uncaught
  errors, unhandled rejections, `console.error`, syntax failures and blank
  screens before the app is shown, and a fatal report blocks the build.
- **Golden benchmark.** Three standard briefs (budget tracker, fitness notes,
  task list with persistence) are checked in CI for seed data, UI Kit v2
  classes, persistence, controls, charts and placeholder copy.
- **`RuntimeQa` decision layer.** Fatal errors block; inconclusive probes and
  preview-only ES module resolution do not create false failures.
- **JS integration harness** (`tools/runtime_probe_check.js`) that runs the
  exact injected probe against a minimal DOM, so error capture is tested
  without an emulator.
- Unit tests for `RuntimeQa`, `GoldenBenchmark`, the probe and a CI step that
  runs the golden benchmark and runtime QA tests explicitly.

### Changed
- Runtime verification now runs automatically after generation, and the cached
  report is reused by Build instead of probing the same code twice.
- Build gate decisions go through `RuntimeQa` so cancellation, fatal errors and
  inconclusive checks are handled consistently.

## [0.7.0] - 2026-10-21

### Added
- **Runtime verification before build (Phase 6).** Generated apps are loaded in
  a hidden WebView with the same bridge shim and UI kit as the preview. A probe
  records uncaught errors, unhandled rejections and `console.error` output, and
  reads the rendered page after boot. A fatal error or a truly blank screen
  stops the build with the actual error instead of shipping a white screen.
  Preview-only ES module resolution is reported as a note, not a failure.
- **Targeted updates.** Follow-ups now ask the model for a small JSON patch
  (`applix_patch`) with `replace`, `insert_after` and `delete` edits, plus
  optional whole-file replacements. `AppPatch` validates every `find` string
  (exact and unique), applies it to the in-memory project, and falls back to a
  full answer only when no safe patch exists. Unchanged code is never rewritten.
- `PATCH MODE` section in the system prompt/SPEC, `AppPatch` and `RuntimeProbe`
  services, unit tests for both, and the `tools/check_phase6.py` CI guard.

### Changed
- The preview and the runtime verifier share the same injected shim, so an app
  that passes verification behaves the same when previewed.
- The duplicate multi-file paragraph in the prompt was removed; the output-shape
  rule now appears once.

### Fixed
- Follow-ups against a loaded app include the current project when the chat has
  no earlier code, so a patch has exact `find` anchors to work with.

## [0.6.0] - 2026-10-21

### Added
- **Blueprint-first generation (Phase 5).** A compact planner call turns the
  request into a validated `AppPlan` (screens, entities, seed records, flows,
  acceptance checks). Generation then receives that plan as a binding spec, so
  apps cover every screen and start with believable data instead of an empty
  shell. Planner failures are non-blocking.
- **UI Kit v2.** Icons (`icon`, `mountIcons`), charts (`sparkline`, `barChart`,
  `donut`), form controls (`.ax-select`, `.ax-check`, `.ax-radio`, `.ax-search`,
  `.ax-stepper`, `.ax-label`, `.ax-icon-btn`) and a wider type of data layouts.
- **Quality bar in the prompt.** Explicit rules for seed data, wired controls,
  CRUD, persistence, navigation, feedback, charts, no placeholder copy and a
  self-review pass against the plan.
- CI guard `tools/check_phase5.py` and tests for plan parsing, the planner
  prompt and the starter kit contract.

### Changed
- In-app API generation now sends the full design contract and request, not just
  the app name and description. This was the largest quality gap between the
  manual prompt flow and one-tap generation.
- The prompt has one design truth: `system-ui`/Roboto, kit `--ax-*` tokens,
  a 720px content column, and multi-file projects for non-trivial apps.
- Style presets now customise kit tokens instead of reintroducing a legacy
  palette, and no longer mention `-apple-system` or hardcoded hex colours.
- Todo and Notes starters were rebuilt on the kit with realistic seed data,
  search/filters, delete confirmation and persistence; all starters use kit
  tokens, safe-area viewports and the Android font stack.

## [0.5.0] - 2026-10-21

### Added
- **Secure vault (Phase 4).** Apps get `iappyx.secure` (`set`, `get`, `has`,
  `remove`, `clear`, `keys`, `size`, `isAvailable`) backed by an AES-256-GCM
  key in the **Android Keystore**. Only ciphertext is persisted, values are
  capped at 256 KB and the key never leaves the keystore. Available in the
  main shell and in background tasks.
- **Local data hardening.** WebView database storage is enabled alongside DOM
  storage, so IndexedDB and localStorage persist across restarts (localStorage
  also for multi-file projects). The prompt now tells the model to use
  IndexedDB for bulky data and the vault for every secret.
- The prompt forbids storing tokens, passwords and keys in `iappyx.save`,
  WebView storage, bundled files or logs.
- CI guards the wiring with `tools/check_phase4.py`, a JVM test for the crypto
  format (round trip, random IV, tamper and wrong-key rejection) and a Dart
  contract test for the bridge index and prompt.
- Background scheduling continues to use the existing alarm/task/trigger
  pipeline (no new WorkManager dependency), which the shell already persists
  across reboots.

## [0.4.0] - 2026-10-21

### Added
- **UI Kit & design components (Phase 3).** Every app now ships a shared
  component kit: `applix-ui.css` (tabs, bottom navigation, segmented control,
  data tables, sheets, toasts, motion helpers) and `applix-ui.js`, a
  dependency-free ES module with `toast`, `openSheet`, `confirmDialog`,
  `mountTabs`, `mountBottomNav`, `mountSegmented` and `stagger`.
- The kit is easy to import in multi-file projects with a relative path
  (`import { toast } from './applix-ui.js'`); `app.json` advertises it under
  `uiKit` (`version`, `css`, `js`).
- The system prompt now forbids hand-written navigation, tab bars, dialogs,
  toasts and table styling and documents every kit component.
- CI guards the kit with `tools/check_ui_kit.py` (assets, selectors, exports,
  packaging, prompt), plus Dart and Kotlin tests.
- Single-file apps keep working unchanged; the kit is injected exactly as
  before and can still be disabled with `<meta name="applix-ui" content="off">`.
- **Multi-file projects (Phase 2).** The model may now answer with a project
  (`index.html` plus `src/*.js`, styles and other text files) instead of one
  document. Files are packaged next to the entry in `assets/app/`, so relative
  ES module imports work in the installed app, and an `app.json` manifest
  records the entry point and routes. Single-file answers keep working
  unchanged and stay the default.
- Project storage now keeps nested relative paths (`src/app.js`), and the
  preview inliner preserves `type="module"` semantics.
- Static guard for unsafe project paths: no absolute paths, no `..`, text
  types only, 1 MB per file and 8 MB per project.

## [0.3.0] - 2026-10-21

### Added
- **Secure app origin (Phase 1).** Apps are now served from
  `https://appassets.androidplatform.net/assets/app/index.html` through
  `WebViewAssetLoader` instead of `file://`. The WebView gets a real https
  origin, which unlocks **ES modules**, **Web Workers**, **IndexedDB** and a
  working **Content-Security-Policy**. The `iappyx` bridge is unchanged
  (37 `addJavascriptInterface` calls, guarded by a static check).
- **Automatic file:// fallback.** If the asset origin fails (interception
  error, missing `app/index.html`), the shell retries once on the legacy
  `file:///android_asset/app/index.html`, so existing apps keep working.
  The background task service (`TaskService`) and the web shell use the same
  origin, so localStorage/IndexedDB see one origin everywhere.
- **Shell tests.** `AssetOriginTest` (JVM) and `AssetLoaderServingTest`
  (Robolectric) verify the full secure-origin URL mapping, foreign-origin
  isolation and the fallback contract. CI runs them on every push.

### Changed
- Shell builds now depend on `androidx.webkit:webkit:1.12.1`.

## [0.2.9] - 2026-10-21

### Fixed
- **No more developer prose on the app screen.** Every AI reply is now hard-extracted: the
  document is taken from the first proper HTML fence, never cut at the first `<`, and
  everything after `</html>` (for example a "Summary of changes made" list) is dropped before
  it can reach the WebView. Sanitizing applies the same rule as a final safety net.
- **A design bar for data apps.** The generation prompt now demands trader-grade screens
  (tabular numbers, up/down color coding, charts, no dead `<input>` fields) and forbids change
  summaries anywhere, including the polish/repair passes.

## [0.2.8] - 2026-10-21

### Added
- **A control pass that proves the app name.** A new Android unit test builds the real shell
  template, patches it with the real injector and checks that the name in the manifest is exactly
  the name the user typed, that no placeholder is left over, that the length in the string pool
  is correct and that a name which does not fit is rejected instead of breaking the build.
  It runs on every push in CI.
- **A check that simulates the whole patch.** tools/check_placeholders.py now patches the built
  shell template with the same algorithm, in the same order, as the injector and then reads the
  binary manifest back: the string pool has to stay complete, the new name and the new package
  have to be in it and no value may get lost.
- **Developer texts are removed deterministically.** A new service strips a changelog, a
  "what's new" list, release notes or a version history from the generated app - before it is
  previewed, before it is shown in the editor and before it is built into the APK. It does not
  depend on the AI polishing the code, so a generated app is always clean.
- **Plain HTML gets the new look.** The UI Kit now has a bridge layer that gives headings,
  buttons, inputs, lists, tables and code blocks the same look as the .ax-* components. The
  built-in templates and older apps get the new design without their code being rewritten, and
  apps that already use the UI Kit components are not changed at all.

### Fixed
- The name of a generated app was limited to 35 characters although the placeholder in the
  template has 37 - the limit is now exactly the length of the placeholder.
- The visual check no longer flags an app that only mentions "release notes" in its content; it
  only flags an actual developer section.

### Changed
- The preview, the code editor and the build all run the same developer text removal, so what
  the user sees is exactly what ends up in the APK.

## [0.2.7] - 2026-10-20

### Fixed
- **The app name is finally the name the user typed.** The injector looked for the placeholder
  "IAPPYX_PLACEHOLDER_LABEL_XXXXXXXXXXXX" while the shell template contains
  "APPLIX_PLACEHOLDER_LABEL_XXXXXXXXXXXX" - the two never matched, so the label was never
  replaced and the generated app was called "APPLIX_PLACEHOLDER_LABEL_XXXXXXXXXXXX" on the
  launcher. The placeholder is aligned now, and the maximum length of a name was lowered to the
  length of the placeholder (35 characters) so it always fits.
- **A check that stops this from happening again.** tools/check_placeholders.py compares every
  placeholder of the injector with the built shell template and fails the build when one of them
  does not match. It runs on every push in CI.
- **No developer texts in the generated app.** The system prompt now forbids changelogs,
  "what's new" lists, release notes and version histories in the app, and the visual check flags
  them so the automatic polish pass removes them.

### Changed
- The app name limit is 35 characters (the length of the placeholder in the template).

## [0.2.6] - 2026-10-20

### Fixed
- **The app name is always exactly what the user typed.** The name is written into the
  binary manifest of the generated app; the placeholder in the shell is replaced including its
  length, so no leftovers of the placeholder can end up in the name.
- **A broken JavaScript file can now be fixed with one tap.** When the preview reports a
  JavaScript syntax error, the preview shows what is broken and a "Fix with AI" button that
  sends the code and the error to the AI and loads the corrected version back into the editor and
  the preview.
- The preview and the refresh button load the app exactly the same way - with the project files
  and the design system - so the preview always matches the built app.

### Changed
- **A new, more polished UI Kit.** The design system that is injected into every app got a
  deeper, calmer dark palette, a gradient primary button, softer elevation, a blurred app bar, a
  hero block, badges, chevrons, field hints and smooth page transitions. The system prompt now
  also demands a native look: a top bar, real spacing, cards or lists, empty and loading states,
  48px touch targets and feedback for every action.

## [0.2.5] - 2026-10-20

### Changed
- **The signing and installing is the original iappyxOS code again, 1:1.** The master key, the
  v2 signature of the generated APKs and the PackageInstaller session are taken unchanged from
  the original project: the key lives in the AndroidKeyStore, is created once and is never
  replaced. All the custom parts that were added in the meantime (a keystore file of our own, a
  hand written certificate writer, a backup of the key in the Downloads folder, an export and
  import of the key, extra signature checks in the installer and the dialogues around them) are
  removed again.
- Consequence: every app that is built with this version is signed with the same key for the
  whole life of the installation, and the apps that are built now can be updated with each
  other without any further action.

## [0.2.4] - 2026-10-20

### Fixed
- **The installer detects a signature conflict itself and offers to replace the app.** When an
  older copy of the app is installed that was signed with a different key, the system used to
  answer with a bare "package invalid". Now the installer compares the signature of the finished
  APK with the installed one before the session starts and the app shows a clear dialog:
  "Replace the existing app" (uninstall the old one, install the new one) - with the fingerprint
  of both, so it is visible what happened.
- **The signing key is never created a second time.** If the stored key cannot be read, the build
  stops with a clear message instead of quietly generating a new key - a new key changes the
  signature of every app that was built before.
- Settings → Signing Key shows the complete SHA-256 fingerprint of the key, so it can be
  compared between two builds at a glance, and explains that a changed fingerprint means the
  apps can no longer be updated.

## [0.2.3] - 2026-10-20

### Fixed
- **The signing key of the generated apps is the same one as before again.** The apps built
  between 0.1.15 and 0.1.19 were signed with a key file; 0.2.0 switched to the AndroidKeyStore,
  which changed the signature of every app. The key file is back, with its own certificate, so
  the apps that are already installed can be updated again. A key is never imported into the
  AndroidKeyStore, because the keystore would issue a new certificate for it and the signature
  would change again.
- **The preview works again.** The refresh button loads the app exactly like the first time
  (project files and design system included) instead of the raw editor content, and the demo apps
  can be previewed before they are built - their code now comes from the same place the build
  takes it.
- The "Preview & Build" section is also shown for the demo apps.

## [0.2.2] - 2026-10-20

### Fixed
- **Applix can be updated over the previous version again.** The version code of the app is now
  derived from the semantic version (major * 100000000 + minor * 100000 + patch), so it always
  grows. The build number that was used before was reset with the 0.2.0 release, and Android
  refuses an update whose version code is lower than the installed one ("App not installed") -
  that is why 0.2.0 and 0.2.1 could not be installed over 0.1.19.
- CI now fails when the version of a release is lower than an already published one, so a
  downgrade can never be published again.
- The VERSION file holds a plain semantic version (0.2.2) - there is no separate build number
  any more that could drift.

## [0.2.1] - 2026-10-20

### Fixed
- **The signing key now survives a reinstall of Applix.** The key stays in the AndroidKeyStore
  (the proven mechanism) and a single backup record of it is kept in the shared Downloads
  folder. That record is not removed when Applix is uninstalled, so on the next start Applix
  restores the very same key automatically - and every app that was signed with it can be
  updated again instead of failing with "signed with a different key".
- The backup is one file with a magic header and a checksum (applix_master_key.aplixkey) - it
  is never appended to and never duplicated. A damaged record is rejected instead of restored.
- Settings → Signing Key shows whether the backup exists and can create or restore it manually.
- The build log states whether the key was taken from the AndroidKeyStore or restored from the
  backup.

## [0.2.0] - 2026-10-20

### Changed
- **The signing goes back to the original iappyxOS mechanism.** The master key lives in the
  AndroidKeyStore of Applix, it is created once and it is never replaced while it exists - the
  same mechanism the project used from the start. All the extra layers (a keystore file in the
  app storage, a copy in the Downloads folder, an import/export flow) are gone again.
- The build log shows the fingerprint of the key that signed the app and the path of the file
  that goes to the system, so it is visible that every build uses the same key.
- The signature of the finished APK is read out of the APK with the platform parser and
  compared with the master key before the install. A mismatch stops the install with a clear
  message instead of letting Android report a broken package.
- The number of bytes that reach the install session is verified before the session is
  committed.
- The package name of a project is logged and never changed by an edit, so an update always
  installs over the existing app.

### Fixed
- The "update required" dialog explains where the signing key lives and that uninstalling
  Applix removes it, and it shows the fingerprint of both the installed app and the current key.
- Settings → Signing Key explains the same instead of offering a key export that cannot work
  with a hardware backed key.

## [0.1.19] - 2026-10-20

### Fixed
- **The signing key now survives the deletion of Applix.** The key was only kept in the private
  storage of the app, so deleting Applix destroyed it and the next build created a new one - the
  apps that were installed before could never be updated again. The key is now mirrored into the
  shared Downloads folder and restored from there automatically when it is missing.
- **The built APK is verified before it is installed.** The signature is read out of the finished
  APK with the platform parser and compared with the master key. A mismatch stops the install
  with a clear message instead of letting Android report it as a broken package.
- **The install logs exactly what goes to the system** (path, size, staged bytes), so a mismatch
  can be traced to the file.
- The package name of a project is never changed by an edit (it is logged now), so an update
  always installs over the existing app.
- Removing an app waits longer for the system to finish the uninstall.

## [0.1.18] - 2026-10-20

### Fixed
- **The master key is now loaded from disk on every build, without exception.**
  The build log now shows "Loaded existing master key from /path/applix_master.p12
  with fingerprint XXXX" when the key was read from disk, or a clear warning when
  the key had to be created. A mismatch can never happen silently.
- **The key is never regenerated while a key file exists.** If the file is present
  but damaged, the build stops with a message instead of signing with a new key.

## [0.1.17] - 2026-10-20

### Fixed
- **The signing key is back to one simple file.** The key is stored as a single keystore file
  again (files/keys/applix_master.p12) instead of several custom files. If the file exists it is
  always used - it is never replaced silently. If it cannot be read the build stops with a clear
  message instead of signing with a new key. The key files of the previous version are migrated
  automatically, so no app loses its signature.
- **"Export key" works again.** The exported file is written to the share folder of the app, which
  is the only place the file provider can share from - that is why the export failed before.
- **Generated apps look like they did before.** The design system no longer overwrites the fonts,
  the line height or the image size of an app, and it now also answers to the variable names the
  system prompt teaches (--primary, --surface, --text, ...), so an app that mixes both systems
  keeps its colors instead of losing them.
- The system theme colors of the device are published under both variable names, so an app that
  follows the "dynamic" style gets the same colors in the preview and in the installed app.

## [0.1.16] - 2026-10-19

### Fixed
- **The signing key can no longer change behind your back.** The master key is stored as plain
  files (PKCS#8 key + X.509 certificate + a fingerprint file) instead of a PKCS#12 keystore.
  Keystore providers differ between Android versions and vendors - a file written by one could
  not be read by the other, and a *new* key was then created silently, which is exactly what
  made every build produce a different signature.
- **A stored key is now used without exception.** If the key files exist they are loaded; if they
  are damaged, the backup copy is used; if that fails too, the build stops with a clear message
  instead of silently signing with a new key.
- Every build now logs which key signed the app ("Signing with master key ...") and the signature
  conflict dialog shows both fingerprints (the installed app and the Applix key), so a mismatch
  is visible instead of mysterious.
- The key can be exported and imported again (Settings → Signing Key). The export is a single
  file with a checksum; the import rejects a file that does not match.

### Changed
- The package installer now knows the package name and the file size of the app it installs, which
  makes the installation smoother and the errors clearer.

## [0.1.15] - 2026-10-19

### Fixed
- **Generated apps keep their signature.** Every app that Applix builds is now signed with one
  stable master key that lives in the private storage of the app. The key is created exactly once
  and is never regenerated, so an update of a generated app always carries the same signature and
  Android accepts it.
  Before, the key lived in the AndroidKeyStore of Applix itself. That key is invalidated when
  Applix is reinstalled with a different signature, when the app data is cleared or after a
  device restore - and a new key was then generated silently. Every app built afterwards was
  signed with a different key than before, which is exactly the "signed with a different key"
  error that blocked updates of the apps users had already installed.
- **The master key can be backed up.** Settings → Signing Key → Export key / Import key. Exporting
  lets the user keep the key; importing it on a new phone (or after a restore) makes the apps
  built with it updatable again.
- The key is checked against the installed app before an update, and the "uninstall & replace"
  dialog now explains that the app was signed with an older Applix key and that this is the last
  time.

## [0.1.14] - 2026-10-19

### Fixed
- **The app no longer sends you back to the API key screen in a loop.** The provider setup
  screen always saves the key and hands the configured provider back, no matter whether you
  leave it with the back button, the system gesture or the new Save button. Before, the system
  back gesture popped without a result and the saved key was read before it had been written.
- The "Generate" button opens the provider setup instead of doing nothing when no usable
  provider is configured, and the AI / Manual switch always shows a clear message about what
  is missing.

### Changed
- **The AI / Manual switch now has an unmistakable state**: the active option uses the primary
  color, a bright border, a check mark and a soft glow, the inactive one is dimmed. When no
  provider is set up yet, the AI option shows an amber warning instead of a silent failure.
- The provider setup screen has a "Save" button next to the back button.

## [0.1.13] - 2026-10-19

### Fixed
- **In-app update can no longer crash the app.** The whole install path is now guarded
  (`Throwable`, not just `Exception`), so a problem in the package installer, in the pending
  intent or in the system dialog is reported as an error instead of taking the app down.
- **The update is checked before it is installed.** The downloaded APK must be signed with the
  same key as the installed app and must have a higher version code - otherwise the install is
  stopped with a clear message ("signed with a different key" / "not newer than the installed
  app") instead of a cryptic system error.
- **A second install path.** If the package installer session is rejected, the APK is handed to
  the system installer through a FileProvider `content://` URI (`ACTION_VIEW`), which is the
  classic and very reliable way to install an APK.
- The FileProvider now covers the folders that are actually used: the built APKs and project
  folders (`files/apps/`), the downloaded updates (`files/updates/`) and the build work
  directory (`files/applix_work/`, the old `iappyxos_work/` entry was stale).
- Hashing the downloaded APK happens in a background isolate, the download progress is throttled
  to 10 updates per second and the install call has a timeout - the app never freezes or waits
  forever.

## [0.1.12] - 2026-10-19

### Added
- **Splash and system bar settings.** A new "Splash & Bars" screen lets you choose the launch
  screen background (a solid color, the gradient of the app icon or the icon itself), whether
  the app icon is shown in the splash, and the colors of the status and navigation bars. The
  settings are stored with the app, written into the project manifest (`app-config.json`) and
  handed to the shell through `app-theme.json`.
- A live preview of the splash screen in the settings.

### Fixed
- **The app icon now shows on Android 8 and newer as well.** The adaptive icon foreground was
  never replaced in the built APK, so the launcher used the static icon of the shell template.
  The icon builder now also renders the adaptive foregrounds (108dp, 5 densities) with the symbol
  inside the 66dp safe zone.

### Compatibility
- Apps that were created before these options existed keep their look: every setting is
  optional and falls back to the colors of the app icon.

## [0.1.11] - 2026-10-19

### Added
- **Built-in code editor.** The files of an app project (index.html, style.css, script.js, ...)
  can now be edited directly in Applix. It is a light, dependency free editor: monospace text
  field, line numbers that follow the scroll, a status bar with the cursor position, a tab bar
  for switching between the project files and a mobile toolbar with the usual insert keys
  (tab, braces, brackets, angle brackets, quotes).
- The editor writes through the project storage, so a saved file is immediately part of the
  next build and of the preview.
- Two entry points: Advanced Settings -> Edit Code while creating or editing an app, and
  "Edit Code" in the app menu in My Apps. The simple creation flow is unchanged.

## [0.1.10] - 2026-10-19

### Added
- **Multi-file projects.** An app is no longer forced into a single HTML file. The project is
  stored on the device as `files/apps/<packageName>/` with `index.html` plus any extra files
  (`style.css`, `script.js`, `app-config.json`, ...), and those files are shipped into the APK
  next to the entry page, so the app can load them with a relative path
  (`<link rel="stylesheet" href="style.css">`, `<script src="script.js">`).
- A "Project files" section in the Create screen: add or remove project files, see their size.
- The preview inlines the project files, so it shows exactly what the installed app shows.
- A small project manifest (`app-config.json`) with the app name, package name, version and the
  list of files.

### Changed
- The project folder moves to its final place (`files/apps/<packageName>/`) as soon as the
  package name is known, and it is removed together with the app when the app is deleted.

### Compatibility
- Apps that only have a single `index.html` keep working exactly as before: the project folder
  is optional, the app record still carries the whole app code, and the build writes the entry
  page when there is no project.

## [0.1.9] - 2026-10-19

### Fixed
- **Building an app no longer deletes the APKs of your other apps.** The finished APK was kept
  in the scratch work directory, which was wiped after every build. Built APKs now live in a
  stable `files/apps/` folder and the work directory is a pure scratch area.
- **Deleting an app now also deletes its APK** (about 40 MB each) from the device, both from My
  Apps and from Settings → Clear All Apps.
- The WebView of a generated app is paused while the app is in the background - animations and
  rendering stop burning CPU and battery (JavaScript timers keep running, so background work is
  not affected).
- A WebView renderer crash (usually out of memory) no longer takes the app down: the app closes
  cleanly with a message instead of "keeps stopping".
- The AI conversation is bounded to the newest messages plus the first one, so a long chat can no
  longer grow the memory without limit (every message carries the whole app code).
- Only the newest update download is kept on the device - the old 40 MB APKs are removed.

## [0.1.8] - 2026-10-19

### Fixed
- **No more "update available" for the version that is already installed.** The notice was kept
  in the app's storage and shown again after every restart, even after the update had been
  installed. The stored notice is now checked against the running version and removed as soon as
  it is obsolete.
- Version parsing strips the build suffix, so "0.1.7+8" is compared as 0.1.7 and not as 0.1.78.

## [0.1.7] - 2026-10-19

### Fixed
- **API key storage is now visible.** The key is still written to the encrypted store, but the
  setup screen now says "API key saved" after every save, and it warns you when the encrypted
  store is not available on the device instead of silently dropping the key. The key never lands
  in SharedPreferences.
- **The model list refreshes correctly.** Tapping refresh now saves the key and the base URL
  first, so the request is made with the key you just typed. When the server does not return a
  model list (or cannot be reached), the usual local models are offered as a fallback and you
  can still type any model ID.
- **"Create Prompt for AI" now works and keeps your work.** The manual prompt is saved on the
  device together with your description, so it survives leaving the screen or restarting the
  app, and it is restored the next time you open the Create screen. The button shows a
  "Creating prompt..." state while it works and confirms with a message when the prompt is
  ready.

## [0.1.6] - 2026-10-19

### Fixed
- **The app could crash while an in-app update was running.** The install was driven by the
  Activity's coroutine scope, which Android cancels as soon as the Activity is destroyed - and
  the Activity IS destroyed while the system replaces the app with the new version. The
  cancelled continuation was then resumed by the install status broadcast, and the resulting
  uncaught `IllegalStateException` inside the broadcast receiver killed the app right when the
  system install dialog was supposed to appear. The install now:
  - runs in a process-lifetime scope and uses the application context for the pending intent,
    the receiver and the install dialog, so it survives the Activity being destroyed,
  - resumes the continuation at most once and only while it is still active,
  - catches every failure inside the status receiver - an exception in a broadcast receiver
    always takes the whole app down,
  - reports a clean error if the system install dialog cannot be shown,
  - catches failures of the install session commit and of the receiver registration.
- The `FLAG_MUTABLE` flag on the install callback is now documented as mandatory: the package
  installer fills the status into that pending intent, and an immutable one would never report
  the result.

## [0.1.5] - 2026-10-19

### Fixed
- **In-app update could fail with "package is invalid"** - the update APK was downloaded into
  the cache directory (which Android may purge at any moment) and the install session was
  committed without checking that every byte had reached it. The update now:
  - downloads into the app's private files directory and is never deleted before the install,
  - verifies the number of received bytes against the expected size and refuses a truncated
    download,
  - re-verifies the SHA-256 of the very file that is about to be installed (natively, right
    before the install) and aborts on a mismatch,
  - counts the bytes written into the package installer session and aborts instead of
    committing an incomplete package,
  - installs on the IO dispatcher - copying ~40 MB into the install session on the main
    thread blocked the UI.
- The update install has its own channel instead of reusing the WiFi Direct channel, and it
  checks the "install unknown apps" permission up front.
- When an install fails, the app explains why and offers a way out: opening the app settings
  (for the missing permission) or the release page (for a manual install). The downloaded file
  is kept so the install can be retried.
- Building and installing a generated app no longer copies the APK into the install session on
  the main thread either.

## [0.1.4] - 2026-10-19

### Added
- **Applix UI Kit** - a complete design system (tokens, typography, spacing, elevation, motion
  and ready-made components for app bars, cards, list rows, buttons, FABs, inputs, chips,
  switches, empty states, skeletons, toasts, bottom sheets and stats) that is injected into every
  generated app as the first stylesheet. Even an average AI result now looks like a native app.
- **UI Kit section in the spec** - the AI is told to build every screen from the `.ax-*`
  components instead of inventing its own CSS.
- **New `ui` bridge module** - `iappyx.ui.*` gives generated apps native chrome:
  status/navigation bar colors, edge-to-edge and immersive mode, screen insets, orientation
  lock, native toasts, native alert/confirm dialogs, haptic feedback, the Android share sheet,
  app settings, keep-screen-on and screen info.
- **8 starter apps** - polished HTML starting points (Todo, Notes, Calculator, Counter,
  Stopwatch, Compass, Device Info, Alarm) that a beginner can build and customise in one tap.
- **Design contract** - every generation request now carries a concrete design contract
  (style, components, spacing, type scale, required states).
- **Visual QA with automatic polish** - after generation, the app is audited for the things
  that make a result look like a web page (missing UI Kit classes, small touch targets, no
  theme color, wrong font stack, content under the status bar, no empty/loading state) and one
  automatic AI pass fixes them.
- **Automatic app icons** - a fresh app now gets a monogram on a generated gradient instead of a
  flat colour.

### Changed
- **Native app shell** - the overscroll glow and pinch-zoom are gone, apps open with a native
  splash screen showing their own icon, and the system bars follow the app theme instead of
  always being dark.
- The starter template in the spec now uses the UI Kit and the correct viewport
  (`viewport-fit=cover`).

## [0.1.3] - 2026-10-19

### Added
- **In-app updates** - the app checks GitHub Releases for a newer version (silently once a day,
  or on demand via Settings → About → Check for updates) and shows a banner on My Apps when one
  is available. The update can be downloaded and installed straight from the app.
- Update downloads are verified against the SHA-256 checksum published with every release, and
  every release now ships a `.sha256` file next to each APK.
- Release checks use ETags and are throttled to once a day, so they never burn through the
  GitHub API rate limit.

### Notes
- Android always asks for confirmation before installing, and an update keeps your generated
  apps and settings because every release is signed with the same key.

## [0.1.2] - 2026-10-19

### Added
- **[Applix Showcase](https://github.com/Konprostart/Applix-showcase)** - a public repository of
  community apps that can be browsed and built from inside the app (Create → Showcase). It
  launches with four example apps: Todo List, Compass, Alarm Test and Bundle Explorer.
- Apps can be submitted straight from the app: My Apps → menu → Submit to Showcase opens a
  pull request against the showcase repository, and CI regenerates the app index on merge.
- Showcase repository tooling: `tools/build_index.py` builds and validates the index, and a
  GitHub Actions workflow keeps it in sync.

## [0.1.1] - 2026-10-19

### Changed
- **Applix launcher icon** — the launcher icon, the adaptive icon and the in-app logo now use the
  Applix mark everywhere. All PNG variants (legacy, round, adaptive foreground) are generated from
  `docs/brand/applix-logo.svg` with `python3 tools/gen_icons.py --apply`.
- **Splash screen** — the launch window is brand dark now, so the app no longer flashes white
  before the first frame.
- Demo template count in Settings and in the docs matches the real number (59).

### Fixed
- The round launcher icon (`@mipmap/ic_launcher_round`) was only defined for Android 8.0+ - the
  PNG variants are now generated for every density, so older devices get it too.
- The built-in icon renderer used a wrong coordinate mapping and vertical instead of diagonal
  gradients, so generated icons did not match the SVG brand mark.

## [0.1.0] - 2026-10-19

First public release of Applix.

### Added
- **Applix container app** — an Android app that turns a description into a real, installed APK
  with its own launcher icon. Building, signing and installing happen entirely on-device.
- **Three creation modes** — AI-generated app, website-as-app wrapper, and manual prompt flow.
- **Native bridge API** — 35 modules (audio, camera, device, location, NFC, sensors, storage,
  bluetooth, SSH, SMB, HTTP client/server, and more) with 281 documented methods, exposed to
  generated apps as `window.iappyx` (with `window.applix` as an alias).
- **AI providers** — Anthropic, OpenRouter, OpenAI, plus any OpenAI-compatible endpoint
  (Ollama, LM Studio, vLLM, ...) with a configurable base URL and an optional API key.
- **Bridge linter** — detects bridge calls that are not documented in the spec, shows them
  before the build, and offers a one-pass AI auto-repair.
- **Preview** — runs the generated app in a sandboxed test environment with a live console,
  before anything is built.
- **Icon editor** — pick an icon, or generate one from the app name.
- **Demo apps** — 57 ready-made apps that exercise the native bridges.
- **Full and web shell templates** — the container ships both a full bridge-enabled shell and a
  lightweight web-only shell for website wrappers.
- **Release pipeline** — versioning driven by the `VERSION` file, a `CHANGELOG.md` that CI
  validates, and automatic GitHub Releases with the container and shell APKs on every `v*` tag.

### Changed
- Project renamed to Applix (`com.konprostart.applix`); `window.applix` kept as an alias for
  `window.iappyx` so existing generated apps keep working.
- Built and published from a public GitHub repository with CI checks on every push.

### Security
- The container APK is signed with a dedicated release key in CI; the key never leaves the
  GitHub Actions secrets and is never committed to the repository.

[Unreleased]: https://github.com/Konprostart/Applix/compare/v0.2.8...HEAD
[0.2.8]: https://github.com/Konprostart/Applix/releases/tag/v0.2.8
[0.2.7]: https://github.com/Konprostart/Applix/releases/tag/v0.2.7
[0.2.6]: https://github.com/Konprostart/Applix/releases/tag/v0.2.6
[0.2.5]: https://github.com/Konprostart/Applix/releases/tag/v0.2.5
[0.2.4]: https://github.com/Konprostart/Applix/releases/tag/v0.2.4
[0.2.3]: https://github.com/Konprostart/Applix/releases/tag/v0.2.3
[0.2.2]: https://github.com/Konprostart/Applix/releases/tag/v0.2.2
[0.2.1]: https://github.com/Konprostart/Applix/releases/tag/v0.2.1
[0.2.0]: https://github.com/Konprostart/Applix/releases/tag/v0.2.0
[0.1.19]: https://github.com/Konprostart/Applix/releases/tag/v0.1.19
[0.1.18]: https://github.com/Konprostart/Applix/releases/tag/v0.1.18
[0.1.17]: https://github.com/Konprostart/Applix/releases/tag/v0.1.17
[0.1.16]: https://github.com/Konprostart/Applix/releases/tag/v0.1.16
[0.1.15]: https://github.com/Konprostart/Applix/releases/tag/v0.1.15
[0.1.14]: https://github.com/Konprostart/Applix/releases/tag/v0.1.14
[0.1.13]: https://github.com/Konprostart/Applix/releases/tag/v0.1.13
[0.1.12]: https://github.com/Konprostart/Applix/releases/tag/v0.1.12
[0.1.11]: https://github.com/Konprostart/Applix/releases/tag/v0.1.11
[0.1.10]: https://github.com/Konprostart/Applix/releases/tag/v0.1.10
[0.1.9]: https://github.com/Konprostart/Applix/releases/tag/v0.1.9
[0.1.8]: https://github.com/Konprostart/Applix/releases/tag/v0.1.8
[0.1.7]: https://github.com/Konprostart/Applix/releases/tag/v0.1.7
[0.1.6]: https://github.com/Konprostart/Applix/releases/tag/v0.1.6
[0.1.5]: https://github.com/Konprostart/Applix/releases/tag/v0.1.5
[0.1.4]: https://github.com/Konprostart/Applix/releases/tag/v0.1.4
[0.1.3]: https://github.com/Konprostart/Applix/releases/tag/v0.1.3
[0.1.2]: https://github.com/Konprostart/Applix/releases/tag/v0.1.2
[0.1.1]: https://github.com/Konprostart/Applix/releases/tag/v0.1.1
[0.1.0]: https://github.com/Konprostart/Applix/releases/tag/v0.1.0
