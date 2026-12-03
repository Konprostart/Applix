#!/usr/bin/env python3
"""Static guard for Phase 1 (secure asset origin).

Verifies, without an emulator, that both shells are wired to
WebViewAssetLoader and that the iappyx bridge was not touched.
The runtime proof that assets are actually served lives in
src/shell_apk/app/src/test (Robolectric integration test).
"""
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SHELLS = {
    "full": ROOT / "src/shell_apk/app/src/main/java/com/applix/generated/placeholder/ShellActivity.java",
    "web": ROOT / "src/shell_apk_web/app/src/main/java/com/applix/generated/placeholder/ShellActivity.java",
}
TASK_SERVICE = ROOT / "src/shell_apk/app/src/main/java/com/applix/generated/placeholder/TaskService.java"
ORIGIN = ROOT / "src/shell_apk/app/src/main/java/com/applix/generated/placeholder/AssetOrigin.java"

REQUIRED = [
    "WebViewAssetLoader",
    "addPathHandler(AssetOrigin.ASSETS_PATH",
    "shouldInterceptRequest",
    "AssetOrigin.APP_URL",
]

errors = []

for name, path in SHELLS.items():
    if not path.exists():
        errors.append(f"{name} shell not found: {path}")
        continue
    text = path.read_text(encoding="utf-8")
    for token in REQUIRED:
        if token not in text:
            errors.append(f"{name} shell is missing {token!r}")
    if 'loadUrl("file:///android_asset/app/index.html")' in text:
        errors.append(f"{name} shell still loads file:// directly")
    if "AssetOrigin.FALLBACK_URL" in text:
        errors.append(f"{name} shell still relies on the file:// fallback")
    if "setAllowFileAccess(true)" in text:
        errors.append(f"{name} shell enables file access")
    if "setAllowFileAccess(false)" not in text:
        errors.append(f"{name} shell does not explicitly disable file access")

task = TASK_SERVICE.read_text(encoding="utf-8")
for token in ["WebViewAssetLoader", "AssetOrigin.APP_URL"]:
    if token not in task:
        errors.append(f"TaskService is missing {token!r}")
if "AssetOrigin.FALLBACK_URL" in task:
    errors.append("TaskService still relies on the file:// fallback")

origin = ORIGIN.read_text(encoding="utf-8")
if "https://appassets.androidplatform.net" not in origin:
    errors.append("AssetOrigin does not use the WebViewAssetLoader origin")
if '"/assets/"' not in origin:
    errors.append("AssetOrigin does not mount /assets/")

full_shell = SHELLS["full"].read_text(encoding="utf-8")
bridge_count = full_shell.count("webView.addJavascriptInterface")
if bridge_count < 37:
    errors.append(
        f"bridge regression: {bridge_count} addJavascriptInterface calls, expected at least 37"
    )

# --- The shipped binaries must agree with the source ------------------------
#
# The source was switched to the secure origin on 2026-10-21, but the templates
# committed in src/container_app/assets/ were last built on 2026-10-19 and kept
# loading `file:///android_asset/app/index.html`. Everything the generation
# layer relies on - ES modules, fetch() for same-origin assets, IndexedDB, a real
# origin for localStorage - silently dies on that opaque origin, which shows up
# as a black screen. Nothing compared source and binary, so the drift was
# invisible for weeks.
ASSETS = ROOT / "src/container_app/assets"
TEMPLATES = {
    "shell_template.apk": "full",
    "shell_template_web.apk": "web",
}
ORIGIN_BYTES = b"https://appassets.androidplatform.net"
LEGACY_APP_URL = b"file:///android_asset/app/index.html"


def dex_contains(apk: pathlib.Path, needle: bytes) -> bool:
    """True when any classes*.dex inside [apk] contains [needle]."""
    import zipfile

    try:
        with zipfile.ZipFile(apk) as archive:
            for name in archive.namelist():
                if name.startswith("classes") and name.endswith(".dex"):
                    if needle in archive.read(name):
                        return True
    except Exception as exc:  # noqa: BLE001 - a broken template is a failure
        errors.append(f"{apk.name} cannot be read as an APK: {exc}")
    return False


for apk_name, shell_name in TEMPLATES.items():
    apk = ASSETS / apk_name
    project = "src/shell_apk_web" if shell_name == "web" else "src/shell_apk"
    if not apk.exists():
        errors.append(f"{apk_name} is missing from src/container_app/assets")
        continue
    if not dex_contains(apk, ORIGIN_BYTES):
        errors.append(
            f"{apk_name} does not contain the secure origin "
            f"{ORIGIN_BYTES.decode()} - it is a stale build from before the "
            f"WebViewAssetLoader switch. Rebuild it: cd {project} && "
            f"gradle assembleRelease, then copy app-release.apk over it."
        )
    if dex_contains(apk, LEGACY_APP_URL):
        errors.append(
            f"{apk_name} still loads {LEGACY_APP_URL.decode()} directly, so "
            f"generated apps get an opaque origin and modules/fetch/localStorage "
            f"break. Rebuild it from {project}."
        )

# The shipped templates carry their own versionCode/versionName in the binary
# manifest. They are build outputs, so a VERSION bump without a rebuild leaves
# every generated app claiming to be the previous release. Comparing the binary
# against VERSION is the only way to see that from the repo.
VERSION_FILE = ROOT / "VERSION"
AAPT2 = (shutil.which("aapt2")
         or next((p for p in (pathlib.Path("/root/android-sdk/build-tools/35.0.0/aapt2"),
                              pathlib.Path("/root/android-sdk/build-tools/34.0.0/aapt2"))
                  if p.exists()), None))

version = VERSION_FILE.read_text(encoding="utf-8").strip() if VERSION_FILE.exists() else ""
if version and AAPT2:
    for apk in (ROOT / "src/container_app/assets/shell_template.apk",
                ROOT / "src/container_app/assets/shell_template_web.apk"):
        if not apk.exists():
            continue
        try:
            out = subprocess.run(
                [str(AAPT2), "dump", "badging", str(apk)],
                capture_output=True, text=True, timeout=120)
            line = next((l for l in out.stdout.splitlines() if l.startswith("package:")), "")
        except Exception as exc:  # aapt2 missing is not a failure of the repo
            print(f"  note: could not read {apk.name} ({exc})")
            continue
        if f"versionName='{version}'" not in line:
            errors.append(
                f"{apk.name} is not built from VERSION {version} ({line[:120]}) - "
                "rebuild the shell templates")

if errors:
    for e in errors:
        print(f"ERROR: {e}")
    sys.exit(1)

print(f"asset loader wiring OK (bridge calls: {bridge_count}, "
      f"{len(TEMPLATES)} shipped templates verified)")
