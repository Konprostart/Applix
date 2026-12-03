#!/usr/bin/env python3
"""Keeps the prompt's reference template identical to the shipped starter.

The system prompt ends with the structural example the model copies. It used to
end with a toy skeleton (`<div id="app"></div>` plus a comment), and generated
apps came out shaped like it: one screen, no navigation, no persistence.

There are now two copies of that example - the prompt (sent to the model) and
`assets/starters/reference.html` (shipped, and run by tools/e2e) - so this guard
makes them one text. Editing one without the other fails CI instead of silently
teaching the model a different app than the one that is tested.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROMPT = ROOT / "src/container_app/assets/system_prompt.md"
STARTER = ROOT / "src/container_app/assets/starters/reference.html"

errors: list[str] = []

for path, label in ((PROMPT, "system prompt"), (STARTER, "reference starter")):
    if not path.exists():
        errors.append(f"missing {label}: {path.relative_to(ROOT)}")

if not errors:
    prompt = PROMPT.read_text(encoding="utf-8")
    starter = STARTER.read_text(encoding="utf-8").strip("\n")

    heading = prompt.find("## Starter template")
    if heading < 0:
        errors.append("system_prompt.md has no '## Starter template' section")
    else:
        block = re.search(r"## Starter template\s*```html\n([\s\S]*?)\n```", prompt[heading:])
        if not block:
            errors.append("the '## Starter template' section has no ```html block")
        else:
            embedded = block.group(1).strip("\n")
            if embedded != starter:
                # Point at the first line that differs instead of dumping 14 KB.
                a = embedded.splitlines()
                b = starter.splitlines()
                line = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y),
                            min(len(a), len(b)))
                errors.append(
                    "the prompt's starter template differs from "
                    "assets/starters/reference.html at line "
                    f"{line + 1}:\n    prompt : {a[line] if line < len(a) else '<end>'}\n"
                    f"    starter: {b[line] if line < len(b) else '<end>'}")

    # The model must be told how to navigate; a template that uses mountScreens
    # while the reference section omits it teaches the wrong thing.
    for needle in ("mountScreens", "data-screen", "ax-screen"):
        if needle not in prompt:
            errors.append(f"system_prompt.md does not document {needle}")

if errors:
    print("starter template check failed:", file=sys.stderr)
    for error in errors:
        print(f"  - {error}", file=sys.stderr)
    sys.exit(1)

print("starter template OK: prompt and reference.html are identical")
