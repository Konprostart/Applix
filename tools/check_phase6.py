#!/usr/bin/env python3
"""Static guard for Phase 6: updates without full rewrites and runtime checks.

Fails when:
  * the prompt no longer documents the targeted patch format
  * follow-ups stopped asking for / applying patches
  * the preview stopped injecting the runtime probe before app code
  * the build gate stopped checking the runtime report
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROMPT = ROOT / "src/container_app/assets/system_prompt.md"
SPEC = ROOT / "SPEC.md"
CREATE = ROOT / "src/container_app/lib/screens/create_screen.dart"
PREVIEW = ROOT / "src/container_app/lib/screens/preview_screen.dart"
PATCH = ROOT / "src/container_app/lib/services/app_patch.dart"
PROBE = ROOT / "src/container_app/lib/services/runtime_probe.dart"
PATCH_TEST = ROOT / "src/container_app/test/app_patch_test.dart"
PROBE_TEST = ROOT / "src/container_app/test/runtime_probe_test.dart"
QA = ROOT / "src/container_app/lib/services/runtime_qa.dart"
QA_TEST = ROOT / "src/container_app/test/runtime_qa_test.dart"
GOLDEN = ROOT / "src/container_app/lib/services/golden_benchmark.dart"
GOLDEN_TEST = ROOT / "src/container_app/test/golden_benchmark_test.dart"
GOLDEN_DIR = ROOT / "src/container_app/test/fixtures/golden"
HARNESS = ROOT / "tools/runtime_probe_check.js"
RESULT = ROOT / "src/container_app/lib/widgets/generate_result_view.dart"
RESULT_TEST = ROOT / "src/container_app/test/generate_result_view_test.dart"
PARSING_TEST = ROOT / "src/container_app/test/generation_parsing_test.dart"
PROMPT_BUILDER = ROOT / "src/container_app/lib/services/prompt_builder.dart"
APP_PLAN = ROOT / "src/container_app/lib/services/app_plan.dart"
PLANNER_PROMPT = ROOT / "src/container_app/assets/planner_prompt.md"
PANEL = ROOT / "src/container_app/lib/widgets/generation_log_panel.dart"
PANEL_TEST = ROOT / "src/container_app/test/generation_log_panel_test.dart"
FIDELITY_TEST = ROOT / "src/container_app/test/generation_pipeline_fidelity_test.dart"

errors: list[str] = []


def read(path: Path, label: str) -> str:
    if not path.exists():
        errors.append(f"missing {label}: {path.relative_to(ROOT)}")
        return ""
    return path.read_text(encoding="utf-8")


prompt = read(PROMPT, "system prompt")
spec = read(SPEC, "SPEC.md")
create = read(CREATE, "create screen")
preview = read(PREVIEW, "preview screen")
patch = read(PATCH, "AppPatch service")
probe = read(PROBE, "RuntimeProbe service")
read(PATCH_TEST, "AppPatch tests")
read(PROBE_TEST, "RuntimeProbe tests")
qa = read(QA, "RuntimeQa service")
read(QA_TEST, "RuntimeQa tests")
golden = read(GOLDEN, "golden benchmark")
read(GOLDEN_TEST, "golden benchmark tests")
read(HARNESS, "runtime probe JS harness")
result = read(RESULT, "generation result view")
read(RESULT_TEST, "generation result view tests")
read(PARSING_TEST, "generation parsing tests")
prompt_builder = read(PROMPT_BUILDER, "prompt builder")
app_plan = read(APP_PLAN, "app plan")
planner = read(PLANNER_PROMPT, "planner prompt")
panel = read(PANEL, "generation log panel")
read(PANEL_TEST, "generation log panel tests")
read(FIDELITY_TEST, "generation pipeline fidelity tests")
for fixture in ("budget", "fitness"):
    read(GOLDEN_DIR / f"{fixture}.html", f"{fixture} golden fixture")

if spec != prompt:
    errors.append("SPEC.md is out of sync with assets/system_prompt.md")

for needle in ("## Targeted updates (PATCH MODE)", '"applix_patch":1',
               '"op":"replace"', '"op":"insert_after"', '"op":"delete"'):
    if needle not in prompt:
        errors.append(f"system_prompt.md is missing {needle!r}")

for needle in ("class AppPatch", "applyToProject", "applyToHtml",
               "occur once", "maxEdits"):
    if needle not in patch:
        errors.append(f"app_patch.dart is missing {needle!r}")

for needle in ("class RuntimeReport", "fatalErrors", "blank", "bootstrap",
               "window.__applixRuntime", "unhandledrejection",
               "probeInteraction", "sampled", "responded", "bool get inert",
               "bootstrapWithoutClicks"):
    if needle not in probe:
        errors.append(f"runtime_probe.dart is missing {needle!r}")

for needle in ("RuntimeProbe.bootstrap", "verifyOnly", "_checkRuntime",
               "RuntimeReport.parse", "usesNativeBridge",
               "RuntimeProbe.bootstrapWithoutClicks"):
    if needle not in preview:
        errors.append(f"preview_screen.dart is missing {needle!r}")

for needle in ("AppPatch.applyToProject", "AppPatch.instruction",
               "_runRuntimeCheck", "_showRuntimeFailure", "RuntimeQa.verify",
               "_enhanceGenerated", "_showProjectAndEnhance", "GenerateResultView",
               "_hasResult", "_generationError", "_describeGenerationError"):
    if needle not in create:
        errors.append(f"create_screen.dart is missing {needle!r}")

for needle in ("class GenerateResultView", "previewTabKey", "codeTabKey",
               "actionsKey", "int _tab = 0", "IndexedStack", "Regenerate",
               "Build APK"):
    if needle not in result:
        errors.append(f"generate_result_view.dart is missing {needle!r}")

for needle in ("class RuntimeQa", "RuntimeQaOutcome", "static Future<RuntimeQaOutcome> verify",
               "report.fatal", "cancelled"):
    if needle not in qa:
        errors.append(f"runtime_qa.dart is missing {needle!r}")

for needle in ("class GoldenBenchmark", "static const briefs", "budget",
               "fitness", "tasks", "iappyx.save", "needsChart",
               "List<GoldenFailure> evaluate"):
    if needle not in golden:
        errors.append(f"golden_benchmark.dart is missing {needle!r}")

for needle in ("runtime_probe.js", "unhandledrejection", "console.error",
               "Runtime probe harness passed"):
    if needle not in read(HARNESS, "runtime probe harness"):
        errors.append(f"runtime_probe_check.js is missing {needle!r}")

# The old duplicate output-shape paragraph must stay gone.
if prompt.count("This also applies when updating or polishing") != 1:
    errors.append("system_prompt.md has a duplicated update paragraph")

# The black-screen runtime guard is the last line of defence for the most
# important product bug in this repository, and CI must fail when it regresses.
# check_runtime_guard.py owns those assertions; run it from here so the
# `check_*.py` family that CI already executes covers it too.
_RUNTIME_GUARD = ROOT / "tools/check_runtime_guard.py"
if _RUNTIME_GUARD.exists():
    import subprocess

    _result = subprocess.run(
        [sys.executable, str(_RUNTIME_GUARD)], capture_output=True, text=True
    )
    if _result.returncode != 0:
        errors.append(
            "runtime guard check failed:\n" + (_result.stderr or _result.stdout).strip()
        )
else:
    errors.append("tools/check_runtime_guard.py is missing")

# The functionality gate is what stops a static mockup from becoming an APK.
# 0.9.19 shipped one because every gate asked "does it render?" and a picture
# renders perfectly. CI must fail if any link in this chain is removed.
FUNCTIONALITY = ROOT / "src/container_app/lib/services/functionality_audit.dart"
FUNCTIONALITY_TEST = ROOT / "src/container_app/test/functionality_audit_test.dart"
functionality = read(FUNCTIONALITY, "FunctionalityAudit service")
read(FUNCTIONALITY_TEST, "FunctionalityAudit tests")

for needle in ("class FunctionalityAudit", "blockingIssues", "canBuild",
               "no-behavior", "dead-controls", "empty-handlers", "image-interface",
               "no-persistence", "buildRepairMessage", "platformScriptIds"):
    if needle not in functionality:
        errors.append(f"functionality_audit.dart is missing {needle!r}")

# The audit is only useful if the build path calls it, before the packager.
if "FunctionalityAudit.blockingIssues" not in create:
    errors.append("create_screen.dart no longer blocks a build on "
                  "FunctionalityAudit.blockingIssues - a static mockup can ship again")
if "_repairFunctionality" not in create:
    errors.append("create_screen.dart no longer repairs a static app")
# Functionality must be repaired *before* the cosmetic passes, or a polish
# rewrite can preserve the mockup.
_repair_at = create.find("_repairFunctionality(")
_bridge_at = create.find("_repairBridgeIssues(current")
_polish_at = create.find("_polishUi(current")
if _repair_at < 0 or _bridge_at < 0 or not (_repair_at < _bridge_at < _polish_at):
    errors.append("_enhanceGenerated must repair functionality, then bridge calls, "
                  "then polish")
if "FunctionalityAudit.canBuild(html)" not in create:
    errors.append("the polish pass can turn a working app into a static one again")

# An unfinished answer must never be built. The old code kept the partial text.
# 0.9.21 moved the decision from an inline `complete` check to
# GenerationResult.isUsable, so the guard pins the new mechanism: the throw must
# be driven by isUsable, and the partial output must be kept for recovery rather
# than built.
if "if (!result.isUsable) {" not in create:
    errors.append("create_screen.dart no longer gates the build on "
                  "GenerationResult.isUsable - a cut-off document can ship again")
if "throw Exception(_generationFailureMessage(result))" not in create:
    errors.append("create_screen.dart no longer fails on a unusable generation")
if "_lastGenerationIncomplete = true;" not in create:
    errors.append("create_screen.dart no longer records an incomplete generation")
if "_lastPartialHtml = result.text;" not in create:
    errors.append("create_screen.dart discards partial output instead of keeping "
                  "it for recovery")

# The user's request must survive planning, repair and polish.
if "_originalPrompt = desc;" not in create:
    errors.append("create_screen.dart no longer keeps the original user prompt")
if "UserRequirements.missing(" not in create:
    errors.append("create_screen.dart no longer checks the document against the "
                  "user's explicit requirements")
if "UserRequirements.extract(" not in create:
    errors.append("create_screen.dart no longer extracts explicit requirements")
if "request: _originalPrompt" not in create:
    errors.append("repair and polish no longer receive the original request")
if "UserRequirements.preserveBlock" not in prompt_builder:
    errors.append("prompt_builder.dart no longer sends the requirements block")
if "Apply every technical requirement from the instructions above" in prompt_builder:
    errors.append("prompt_builder.dart tells the model to obey the design contract "
                  "over the user's request again")
if "binding spec" in app_plan:
    errors.append("app_plan.dart calls the plan binding again, so it can override "
                  "the user's request")
# The system prompt used to repeat the same override, independently of the plan
# block, so both had to be fixed.
if "binding spec" in prompt or "binding spec" in spec:
    errors.append("the system prompt still calls the APP PLAN a binding spec, so a "
                  "narrowed plan can override the user's request")
if "Do not copy its shape as a" not in prompt:
    errors.append("system_prompt.md no longer tells the model not to replace the "
                  "user's app with the reference template")
if "1-5 screens" in planner:
    errors.append("planner_prompt.md caps the plan at five screens again")

for needle in ("A picture is not an app", "An image as the interface",
               "No JavaScript of your own",
               "Controls with nothing bound to them"):
    if needle not in prompt:
        errors.append(f"system_prompt.md is missing the mockup prohibition {needle!r}")

# --- Classic scripts, never modules by accident -----------------------------
#
# The corruption bug: `hasImports`/`hasExports` searched the raw text with
# regexes, so a comment saying `import records from "backup.json"` turned a
# classic script into a module. Module scope hid every top-level function, so
# `onclick` handlers died with `ReferenceError: ... is not defined` while the
# page still painted. The decision must come from a token stream.
SANITIZER = ROOT / "src/container_app/lib/services/script_sanitizer.dart"
LEXER = ROOT / "src/container_app/lib/services/js_lexer.dart"
REPAIR = ROOT / "src/container_app/lib/services/project_repair.dart"
LEXER_CHECK = ROOT / "src/container_app/tool/dart_checks/script_lexer_check.dart"
REPAIR_CHECK = ROOT / "src/container_app/tool/dart_checks/project_repair_check.dart"
SANITIZER_TEST = ROOT / "src/container_app/test/script_sanitizer_regression_test.dart"
REPAIR_TEST = ROOT / "src/container_app/test/project_repair_test.dart"
IMPORT_FIXTURE = ROOT / "tools/e2e/fixtures/08-import-comment.html"

sanitizer = read(SANITIZER, "ScriptSanitizer")
lexer = read(LEXER, "JS lexer")
repair = read(REPAIR, "ProjectRepair service")
read(LEXER_CHECK, "lexer regression check")
read(REPAIR_CHECK, "repair regression check")
sanitizer_test = read(SANITIZER_TEST, "sanitizer regression tests")
read(REPAIR_TEST, "repair payload tests")
read(IMPORT_FIXTURE, "import-comment fixture")

if "import 'js_lexer.dart';" not in sanitizer:
    errors.append("script_sanitizer.dart no longer uses the token stream, so a "
                  "comment or string can be read as module syntax again")
if "JsLexer.tokenize(" not in sanitizer:
    errors.append("script_sanitizer.dart does not tokenize before deciding "
                  "classic vs module")
for banned in ("_identImport", "_identImportFrom", "_exportToken"):
    if banned in sanitizer:
        errors.append(f"script_sanitizer.dart reintroduced the raw-text pattern "
                      f"{banned}, which matches comments and strings")
if "isStaticImportStatement" not in lexer or "isExportKeyword" not in lexer:
    errors.append("js_lexer.dart no longer classifies import/export keywords")
if "class RepairValidator" not in repair:
    errors.append("project_repair.dart lost the repair validator")

# Fix with AI must send the whole project and check the answer before applying.
for needle in ("ProjectRepair.buildMessage(", "RepairValidator.validate(",
               "GenerationEngine.generateDocument("):
    if needle not in preview:
        errors.append(f"preview_screen.dart no longer calls {needle} in the "
                      f"repair path")
if "widget.htmlContent}\n\`\`\`" in preview:
    errors.append("preview_screen.dart sends only the entry document to the "
                  "repair model again")
if "onProjectFixed" not in preview or "_applyRepairedProject" not in create:
    errors.append("a repaired project no longer reaches the build input")
if "preview-fix-ai-key" not in preview:
    errors.append("the embedded result lost its Fix with AI action")
if "RepairValidator" not in repair:
    errors.append("the repair validator is gone")

# The prompt must not forbid the words, only the module statements.
if "Never write the words `export`" in prompt:
    errors.append("system_prompt.md forbids the words import/export again, which "
                  "contradicts its own data import/export requirement")
if "This is about JavaScript **module syntax**" not in prompt:
    errors.append("system_prompt.md no longer separates module syntax from data "
                  "import/export features")

# The regression tests must exist and carry the reported case.
if "import sample data from" not in sanitizer_test:
    errors.append("script_sanitizer_regression_test.dart lost the reported case")

if errors:
    for error in errors:
        print(f"ERROR: {error}")
    sys.exit(1)
print("Phase 6 checks passed.")
