#!/usr/bin/env python3
"""Guard for the runtime guard (assets/applix-runtime.js).

The black-screen fix only holds if the *same* runtime runs in the preview and in
the installed APK. This check fails when the three consumers of that file drift
apart, or when the file stops doing the job it exists for:

  * assets/applix-runtime.js exists, parses as JavaScript and is bundled
  * it builds window.iappyx before the first app script (the root cause of the
    black screen was that the namespace was created only after `load`)
  * it records errors and renders a visible failure card
  * AppGenerator injects it at build time instead of carrying its own copy
  * PreviewScreen injects the same asset, so preview == APK
  * no duplicated inline copy of the guard is left behind
"""
from __future__ import annotations

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUNTIME = ROOT / "src/container_app/assets/applix-runtime.js"
PUBSPEC = ROOT / "src/container_app/pubspec.yaml"
GENERATOR = ROOT / "src/container_app/android/app/src/main/kotlin/com/konprostart/applix/AppGenerator.kt"
PREVIEW = ROOT / "src/container_app/lib/screens/preview_screen.dart"
UI_KIT = ROOT / "src/container_app/lib/services/ui_kit.dart"
UI_KIT_DOC = ROOT / "src/container_app/lib/services/ui_kit_document.dart"

REQUIRED_MARKERS = [
    ("window.iappyx", "builds the window.iappyx namespace"),
    ("window.__applixRuntime", "publishes its report for tests"),
    ("addEventListener('error'", "captures uncaught errors"),
    ("unhandledrejection", "captures unhandled rejections"),
    ("applix-runtime-error", "renders a visible failure card"),
    ("hasVisibleContent", "checks that something is really visible"),
    ("isIllegible", "treats unreadable text as a black screen"),
    # An invisible <body> used to hide the failure card as well, so the user got
    # a black screen and the diagnostic never reached them.
    ("rescueVisibility", "un-hides a screen that CSS keeps invisible"),
    ("installStorage", "replaces web storage that throws on this origin"),
    ("RESOURCE_TAGS", "reports a failed script/asset load with its URL"),
    ("document.documentElement || document.body", "attaches the card outside <body>"),
    ("'opacity', '1', 'important'", "forces the rescued screen visible"),
]

# The watchdog must keep looking for longer than the first three seconds: a card
# left on top of a screen that paints at 5s is a permanent false black screen,
# and a hide that happens at 6s must still be caught.
REQUIRED_BEHAVIOURS = [
    ("poll(", "re-checks visibility over time instead of twice"),
    ("R.origin", "records the document origin for diagnosis"),
]

errors: list[str] = []


def read(path: Path, label: str) -> str:
    if not path.exists():
        errors.append(f"{label} is missing: {path.relative_to(ROOT)}")
        return ""
    return path.read_text(encoding="utf-8")


runtime = read(RUNTIME, "the runtime guard")
generator = read(GENERATOR, "AppGenerator.kt")
preview = read(PREVIEW, "preview_screen.dart")
ui_kit = read(UI_KIT, "ui_kit.dart")
ui_kit_doc = read(UI_KIT_DOC, "ui_kit_document.dart")
pubspec = read(PUBSPEC, "pubspec.yaml")

for marker, why in REQUIRED_MARKERS:
    if marker not in runtime:
        errors.append(f"applix-runtime.js no longer {why} (missing {marker!r})")

for marker, why in REQUIRED_BEHAVIOURS:
    if marker not in runtime:
        errors.append(f"applix-runtime.js no longer {why} (missing {marker!r})")

# Two setTimeout(check, ...) calls were the old watchdog: it stopped looking after
# three seconds, so a late paint kept the card forever.
if runtime.count("setTimeout(check") > 0:
    errors.append("applix-runtime.js is back to the two-shot visibility check")

if "buildBridge()" not in runtime:
    errors.append("applix-runtime.js does not build the bridge namespace itself")

# The namespace must be created before the load event, not inside it: that was
# the bug. A `load` listener that only builds the bridge is a regression.
if re.search(r"addEventListener\('load',\s*function\s*\(\)\s*\{\s*buildBridge", runtime):
    errors.append("applix-runtime.js builds the bridge only on 'load' again")

# JavaScript syntax. Node is optional: this machine has it, CI may not.
node = shutil.which("node")
if node and runtime:
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as handle:
        handle.write(runtime)
        tmp = handle.name
    try:
        result = subprocess.run([node, "--check", tmp], capture_output=True, text=True)
        if result.returncode != 0:
            errors.append("applix-runtime.js is not valid JavaScript:\n" + result.stderr.strip())
    finally:
        Path(tmp).unlink(missing_ok=True)

# One source of truth: the packager reads the asset, the preview reads the asset.
if "RUNTIME_ASSET" not in generator:
    errors.append("AppGenerator does not reference RUNTIME_ASSET")
if "applix-runtime.js" not in generator:
    errors.append("AppGenerator does not read assets/applix-runtime.js")
if "injectRuntimeGuard" not in generator:
    errors.append("AppGenerator does not inject the runtime guard")
if 'id=\\"applix-boot-guard\\"' in generator or "BOOT_GUARD = \"\"\"" in generator:
    errors.append("AppGenerator still carries its own inline boot guard copy")

if "loadRuntime" not in preview:
    errors.append("preview_screen.dart does not load the runtime guard asset")
if 'id="applix-runtime"' not in preview:
    errors.append("preview_screen.dart does not inject the runtime guard")
if "_bootGuard" in preview:
    errors.append("preview_screen.dart still carries its own inline boot guard copy")
if "runtimeAssetPath" not in ui_kit:
    errors.append("ui_kit.dart does not expose the runtime asset path")

if "assets/applix-runtime.js" not in pubspec:
    errors.append("pubspec.yaml does not bundle assets/applix-runtime.js")

# The UI kit stylesheet must be injected from the same head position by both
# sides, otherwise an app can look different in the preview and in the APK.
if "openHeadEnd" not in ui_kit_doc:
    errors.append("ui_kit_document.dart lost the shared head-injection helper")
if "HEAD_TAG" not in generator:
    errors.append("AppGenerator does not locate the real <head> tag")

# The prompt is a runtime contract too. Both prompt surfaces once told the model
# to poll for the bridge (the classic black screen) and that fetch() fails from
# file:// (true of the old shells, false since the secure asset origin). A model
# that follows stale instructions produces a broken app no guard can fix.
prompt_files = {
    "system_prompt.md": read(ROOT / "src/container_app/assets/system_prompt.md",
                             "system prompt"),
    "prompt_builder.dart": read(ROOT / "src/container_app/lib/services/prompt_builder.dart",
                                "prompt builder"),
}
for name, text in prompt_files.items():
    if "iappyx is not defined" in text and "poll" in text.lower():
        errors.append(f"{name} still tells the model to poll for the bridge")
    if re.search(r"setTimeout\(_?init,", text):
        errors.append(f"{name} contains a bridge polling init pattern")
    if "fetch() fails from file://" in text:
        errors.append(f"{name} still claims fetch() fails from file://")

if errors:
    print("Runtime guard check failed:", file=sys.stderr)
    for error in errors:
        print(f"  - {error}", file=sys.stderr)
    sys.exit(1)

print("Runtime guard OK: shared by preview and packager, "
      f"{len(REQUIRED_MARKERS)} behaviours present")
