#!/usr/bin/env python3
"""Extracts the built-in demo apps from AppGenerator.kt into a folder.

The 59 demos are Kotlin raw strings. They are the reference corpus users see in
the app, so they are the honest "before" baseline for app quality - and they are
what tools/quality/benchmark.js should score.

    python3 tools/quality/extract_demos.py --out /tmp/demos
    node tools/quality/benchmark.js --dir /tmp/demos

The extracted files are build inputs for a measurement only; nothing in the repo
is modified.
"""
from __future__ import annotations

import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
GENERATOR = ROOT / "src/container_app/android/app/src/main/kotlin/com/konprostart/applix/AppGenerator.kt"

# private fun todoApp(label: String) = """<!DOCTYPE html> ... """
DEMO = re.compile(
    r'(?:private\s+)?fun\s+(\w+)\s*\(\s*label\s*:\s*String\s*\)\s*=\s*"""([\s\S]*?)"""')


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args()

    source = GENERATOR.read_text(encoding="utf-8")
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    count = 0
    for match in DEMO.finditer(source):
        name, body = match.group(1), match.group(2)
        if "<" not in body:
            continue
        # Kotlin string interpolation: the demos only interpolate the app label.
        body = body.replace("$label", "Demo App")
        body = body.replace("${label}", "Demo App")
        # Kotlin raw strings ("""...""") do NOT process escapes: a literal
        # \n in the source is a backslash and an n in the app's JavaScript. Do
        # not unescape here - doing so silently rewrites the app's code.
        (out / f"{name}.html").write_text(body, encoding="utf-8")
        count += 1

    if not args.quiet:
        print(f"extracted {count} demo apps -> {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
