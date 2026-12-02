#!/usr/bin/env python3
"""Packs a prepared app into the real shell template, the way the packager does.

`ApkInjector` writes every asset to `assets/app/<name>` (see
`entries["assets/app/$name"]`). This script performs the same asset step on the
shipped shell template so the final bytes can be inspected and run:

    node tools/e2e/prepare.js --doc tools/e2e/fixtures/05-bridge.html --out /tmp/app
    python3 tools/e2e/pack-apk.py --app /tmp/app --out /tmp/app.apk
    python3 tools/e2e/pack-apk.py --app /tmp/app --out /tmp/app.apk --extract /tmp/app-assets

It does not patch the manifest or sign the APK - that is the injector's job and
needs the Android toolchain. What it proves is the part this fix touches: that
the runtime guard, the UI kit and the app files really end up in the archive at
the paths the shell serves.
"""
from __future__ import annotations

import argparse
import shutil
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = ROOT / "src/container_app/assets/shell_template_web.apk"
ASSET_PREFIX = "assets/app/"

def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True, help="prepared app directory")
    parser.add_argument("--out", required=True, help="output apk")
    parser.add_argument("--template", default=str(TEMPLATE))
    parser.add_argument("--extract", help="also extract assets/app to this directory")
    args = parser.parse_args()

    app = Path(args.app)
    template = Path(args.template)
    if not template.exists():
        print(f"template not found: {template}", file=sys.stderr)
        return 1
    if not (app / "index.html").exists():
        print(f"no index.html in {app}", file=sys.stderr)
        return 1

    files = {}
    for path in sorted(app.rglob("*")):
        if path.is_file():
            files[ASSET_PREFIX + path.relative_to(app).as_posix()] = path.read_bytes()

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(template) as source, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as target:
        for item in source.infolist():
            if item.filename in files or item.filename == ASSET_PREFIX:
                continue
            target.writestr(item, source.read(item.filename))
        for name, data in files.items():
            target.writestr(name, data)

    print(f"packed {len(files)} asset(s) into {out}")
    for name in files:
        print(f"  {name}")

    if args.extract:
        destination = Path(args.extract)
        if destination.exists():
            shutil.rmtree(destination)
        with zipfile.ZipFile(out) as archive:
            for name in files:
                target = destination / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(archive.read(name))
        print(f"extracted assets to {destination}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
