# Application quality in Applix

This document is about the **apps Applix generates**, not about Applix itself.
It records what makes a generated app professional, how that is measured, and
which pipeline steps enforce it.

## 1. The generation pipeline

```
user description
  ↓  planner_prompt.md          → a small APP PLAN (screens, entities, seed, acceptance)
  ↓  system_prompt.md           → the design contract, the bridge reference and a
  ↓                               complete reference app as the structural example
  ↓  provider call (Anthropic / OpenRouter / OpenAI-compatible)
  ↓  DocumentCompletion + GenerationEngine   → continues a cut-off answer
  ↓  AppProject.parseModelOutput             → single file or multi-file project
  ↓  ScriptSanitizer.normalize               → module syntax, hidden roots, and the
  ↓                                            deterministic repairs below
  ↓  UiAuditor + one polish pass             → fixes layout/component/structure gaps
  ↓  FunctionalityAudit                       → the app must be *usable*, not just render
  ↓  RuntimeQa probe                          → the app must actually start, and
  ↓                                            its controls must do something
  ↓  AppGenerator (Kotlin)                    → UI kit + runtime guard into the APK
```

Only two of those steps use a model. Everything else is deterministic and is the
part this document can guarantee.

## 2. What "professional" means here

The rubric in `tools/quality/benchmark.js`, eleven criteria worth ten points
each:

| Criterion | Passes when |
|---|---|
| renders | real text and controls after the pipeline |
| clean | no runtime error and no failure card |
| interactive | clicking the controls changes something (or calls a bridge) |
| navigation | `mountScreens()` or at least two `.ax-screen` sections |
| dashboard | summary/stats markup (`.ax-stat`, `.ax-num`, `.summary`) |
| chart | `donut()`, `barChart()`, `sparkline()`, `<canvas>` or `.ax-chart` |
| list | `.ax-list`/`.ax-row` **and** an `.ax-empty` state |
| form | an input or select **and** `openSheet()`/`showError()` |
| persistence | `iappyx.save` **and** `iappyx.load` |
| search | `type="search"`, `.ax-search`, `.ax-segmented` or `.ax-chip` |
| theme | `data-applix-theme`, `theme-color` or `prefers-color-scheme` |

Seven criteria are **core** (`renders`, `clean`, `interactive`, `navigation`,
`list`, `form`, `persistence`). A score without them is not "usable", whatever the total says -
that gate exists because a one-screen page with a chart could otherwise score 80.

Grades: `professional` = every criterion; `usable` = all core, some polish
missing; `prototype` = renders but misses core; `toy` = does not render;
`static mockup` = every control did nothing when clicked, which outranks the
score because it is a different kind of failure, not a lower amount of polish.

`interactive` is the only criterion that cannot be faked. Every other rule is a
regex over the source; this one runs the app, clicks up to eight visible
controls and counts DOM mutations and bridge calls. It exists because 0.9.19
shipped a static mockup that passed every render-based check.

The rubric targets business/data apps. A stopwatch is not expected to reach
`usable`; the seven target briefs are expense, inventory, restaurant, CRM,
e-commerce, booking and analytics.

## 3. Running it

```bash
node tools/quality/benchmark.js                      # the shipped starters
node tools/quality/benchmark.js --dir /tmp/generated  # any folder of .html
node tools/quality/benchmark.js --brief crm           # only apps for one brief
python3 tools/quality/extract_demos.py --out /tmp/demos
node tools/quality/benchmark.js --dir /tmp/demos      # the built-in demos
```

Every candidate is run through the **real** pipeline: `tools/e2e/prepare.js`
applies the Dart sanitizer, the UI kit and the runtime guard, and
`tools/e2e/harness.js` executes the result in the APK-equivalent environment.
Nothing is scored from the raw file on disk.

## 4. Baseline (measured, not estimated)

Measured on the corpus as it was before the quality work in 0.9.18:

| Corpus | Average | Notes |
|---|---|---|
| Built-in demos (59) | see the run in the release notes | median source ≈ 4.5 KB, 0/59 use the kit's navigation, 0/59 load `applix-ui.js`, 12/59 persist |
| Starters (10, incl. the reference app) | 78/100 | `reference` 100, `expensetracker` 90, small utilities 70-80 |

The demos are the reason generated apps looked basic: they are the examples the
product ships, and they are single-screen pages without navigation or a design
system. `assets/starters/reference.html` is the counter-example and is now the
structural example inside the system prompt.

## 5. Deterministic repairs (`lib/services/document_repair.dart`)

Applied to every document on the one path preview, runtime probe and the APK all
share, so they cannot diverge:

- inject `<script src="applix-ui.js">` when the app calls a kit helper but never
  loads the kit (the `ReferenceError` that freezes a first render);
- add `viewport-fit=cover` and `user-scalable=no` to the viewport meta, or the
  meta itself;
- add `<meta name="theme-color">`;
- give `html, body` a full height so the WebView background cannot show through.

Every repair is idempotent and additive. Covered by
`src/container_app/tool/dart_checks/document_repair_check.dart`.

## 6. Truncation (`lib/services/document_completion.dart`, `generation_engine.dart`)

Providers answer with a fixed `max_tokens` budget. A professional app is often
longer, and the answer then simply stops - a valid response, cut mid-statement.
The generator now:

1. reads `stop_reason` / `finish_reason` from every provider;
2. treats an unclosed document as incomplete even when the provider claims it
   finished;
3. asks for the exact continuation, stitches it on (overlap-safe), up to
   `DocumentCompletion.maxContinuations`;
4. reports when it is still incomplete instead of pretending the app is whole.

Covered by `tool/dart_checks/document_completion_check.dart` and
`tool/dart_checks/generation_engine_check.dart`, both runnable without Flutter:

```bash
cd src/container_app
dart run tool/dart_checks/document_completion_check.dart
dart run tool/dart_checks/generation_engine_check.dart
dart run tool/dart_checks/document_repair_check.dart
```

## 7. Keeping the prompt honest

`tools/check_starter_template.py` fails when the reference app embedded in
`system_prompt.md` differs from `assets/starters/reference.html`. Both copies are
intentional (the prompt sends text, the app ships a file) and this guard is what
keeps them one text. The prompt used to end with a toy skeleton; that is exactly
how the drift started.

`tools/check_ui_kit.py` additionally requires the exported kit API, the prompt
and `UiAuditor.kitApi` to be the same list, so a helper the model is told about
always exists.
