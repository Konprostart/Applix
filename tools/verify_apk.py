#!/usr/bin/env python3
"""Verify a built Applix APK before it is published.

A successful Gradle build does not prove that the APK on disk is the app we
think it is. The release signature can silently fall back to the debug key (see
`android/app/build.gradle`), the package id can drift, and the version code can
go backwards - all of which produce an APK that installs but can never update
an existing Applix.

This script reads the produced bytes and fails loudly:

  * signing certificate SHA-256 must equal the official release fingerprint
  * the APK scheme must be v2 (or newer)
  * the package id must be unchanged
  * the version code must be at least the expected one
  * optionally: the version code must be higher than a previous APK's

Usage:
  python3 tools/verify_apk.py --apk dist/Applix-0.9.15-container.apk \
      --fingerprint 4B:C6:...:A8:34 \
      --package com.konprostart.applix \
      --min-version-code 900015 \
      --previous /tmp/previous/Applix-0.9.14-container.apk

  # Inspect only (prints what the APK actually contains):
  python3 tools/verify_apk.py --apk some.apk --print-only

The official fingerprint is the single source of truth in
`tools/release_identity.py`; passing `--fingerprint` is optional and only
checked for agreement.

Exit status is 0 only when every requested check passes.
"""
from __future__ import annotations

import argparse
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


# --------------------------------------------------------------------------
# Android build-tools discovery
# --------------------------------------------------------------------------

def build_tools_dir() -> Path:
    """The newest installed build-tools directory that has apksigner."""
    candidates = []
    for base in (os.environ.get("ANDROID_HOME"), os.environ.get("ANDROID_SDK_ROOT"),
                 "/root/android-sdk", "/usr/lib/android-sdk", "/opt/android-sdk"):
        if not base:
            continue
        candidates.extend(glob.glob(os.path.join(base, "build-tools", "*")))
    for path in sorted(candidates, reverse=True):
        if os.path.exists(os.path.join(path, "apksigner")):
            return Path(path)

    on_path = shutil.which("apksigner")
    if on_path:
        return Path(on_path).resolve().parent

    sys.exit("ERROR: no Android build-tools with apksigner found "
             "(set ANDROID_HOME)")


def _run(command: list[str], env: dict[str, str] | None = None) -> str:
    result = subprocess.run(command, capture_output=True, text=True, env=env)
    output = (result.stdout or "") + (result.stderr or "")
    if result.returncode != 0 and not output.strip():
        sys.exit(f"ERROR: {' '.join(command)} failed with {result.returncode}")
    return output


# --------------------------------------------------------------------------
# Inspectors
# --------------------------------------------------------------------------

def normalize_fingerprint(value: str) -> str:
    return re.sub(r"[^0-9a-f]", "", value.lower())


def signing_info(apk: Path) -> dict:
    """Certificate fingerprints and the schemes the APK actually uses."""
    tools = build_tools_dir()
    # --verbose is what prints the "Verified using vN scheme" lines; the
    # fingerprint comes from --print-certs.
    output = _run([str(tools / "apksigner"), "verify", "--verbose", "--print-certs", str(apk)])

    if "DOES NOT VERIFY" in output.upper():
        sys.exit(f"ERROR: {apk.name} is not correctly signed\n{output}")

    digests = re.findall(r"Signer #(\d+) certificate SHA-256 digest: ([0-9a-fA-F]+)", output)
    if not digests:
        sys.exit(f"ERROR: could not read a signing certificate from {apk.name}\n{output}")

    schemes = {
        "v1": bool(re.search(r"Verified using v1 scheme \(JAR signing\): true", output)),
        "v2": bool(re.search(r"Verified using v2 scheme \(APK Signature Scheme v2\): true", output)),
        "v3": bool(re.search(r"Verified using v3 scheme \(APK Signature Scheme v3\): true", output)),
    }
    dn = re.search(r"Signer #1 certificate DN: (.+)", output)
    return {
        "signers": len(digests),
        "sha256": normalize_fingerprint(digests[0][1]),
        "dn": dn.group(1).strip() if dn else "",
        "schemes": schemes,
    }


def manifest_info(apk: Path) -> dict:
    """Package id, versionCode and versionName from the binary manifest."""
    tools = build_tools_dir()
    aapt = tools / "aapt"
    if not aapt.exists():
        aapt = tools / "aapt2"
    if not aapt.exists():
        sys.exit("ERROR: no aapt/aapt2 in build-tools")

    env = dict(os.environ)
    # aapt refuses to run without ANDROID_DATA, even when it only reads a file.
    if "ANDROID_DATA" not in env:
        env["ANDROID_DATA"] = tempfile.mkdtemp(prefix="applix-aapt-")

    output = _run([str(aapt), "dump", "badging", str(apk)], env=env)
    match = re.search(
        r"package: name='([^']*)' versionCode='([^']*)' versionName='([^']*)'", output)
    if not match:
        sys.exit(f"ERROR: could not read the manifest of {apk.name}\n{output[:2000]}")
    name, version_code, version_name = match.groups()
    return {
        "package": name,
        "version_code": int(version_code) if version_code.isdigit() else version_code,
        "version_name": version_name,
    }


# --------------------------------------------------------------------------
# Main
# --------------------------------------------------------------------------

def main() -> int:
    parser = argparse.ArgumentParser(description="Verify an Applix APK")
    parser.add_argument("--apk", required=True, type=Path)
    parser.add_argument("--fingerprint", help="expected certificate SHA-256 digest")
    parser.add_argument("--package", help="expected applicationId")
    parser.add_argument("--min-version-code", type=int,
                        help="the version code must be at least this")
    parser.add_argument("--previous", type=Path,
                        help="a previously published APK; the new version code must be higher")
    parser.add_argument("--require-scheme", default="v2",
                        choices=["v1", "v2", "v3"],
                        help="signature scheme the APK must carry (default: v2)")
    parser.add_argument("--print-only", action="store_true",
                        help="print what the APK contains without asserting anything")
    args = parser.parse_args()

    if not args.apk.exists():
        sys.exit(f"ERROR: {args.apk} does not exist")

    signing = signing_info(args.apk)
    manifest = manifest_info(args.apk)

    print(f"APK        : {args.apk}")
    print(f"package    : {manifest['package']}")
    print(f"versionName: {manifest['version_name']}")
    print(f"versionCode: {manifest['version_code']}")
    print(f"certificate: {signing['dn']}")
    print(f"SHA-256    : {signing['sha256'].upper()}")
    print(f"schemes    : {', '.join(k for k, v in signing['schemes'].items() if v) or 'none'}")

    if args.print_only:
        return 0

    problems: list[str] = []

    expected = args.fingerprint
    if expected is None:
        try:
            sys.path.insert(0, str(ROOT / "tools"))
            from release_identity import RELEASE_CERT_SHA256  # noqa: E402

            expected = RELEASE_CERT_SHA256
        except Exception:
            expected = None

    if expected:
        if normalize_fingerprint(expected) != signing["sha256"]:
            problems.append(
                "certificate mismatch:\n"
                f"    expected {normalize_fingerprint(expected).upper()}\n"
                f"    actual   {signing['sha256'].upper()}")
    else:
        problems.append("no expected fingerprint given and tools/release_identity.py missing")

    if not signing["schemes"].get(args.require_scheme):
        problems.append(f"the APK does not carry the {args.require_scheme} signature scheme")

    if signing["signers"] != 1:
        problems.append(f"expected exactly one signer, found {signing['signers']}")

    debug_marker = "CN=Android Debug"
    try:
        sys.path.insert(0, str(ROOT / "tools"))
        from release_identity import DEBUG_CERT_DN_MARKER  # noqa: E402

        debug_marker = DEBUG_CERT_DN_MARKER
    except Exception:
        pass
    if debug_marker in signing["dn"]:
        problems.append(
            "the APK is signed with the Android DEBUG key - it can never update "
            "an existing Applix installation and must not be released")

    if args.package and manifest["package"] != args.package:
        problems.append(
            f"package mismatch: expected {args.package}, found {manifest['package']}")

    if args.min_version_code is not None:
        code = manifest["version_code"]
        if not isinstance(code, int) or code < args.min_version_code:
            problems.append(
                f"versionCode {code} is below the required {args.min_version_code}")

    if args.previous is not None:
        if not args.previous.exists():
            problems.append(f"previous APK {args.previous} not found")
        else:
            previous = manifest_info(args.previous)
            code, old = manifest["version_code"], previous["version_code"]
            print(f"previous   : {args.previous.name} "
                  f"versionName={previous['version_name']} versionCode={old}")
            if not isinstance(code, int) or not isinstance(old, int):
                problems.append("could not compare version codes")
            elif code <= old:
                problems.append(
                    f"versionCode {code} is not higher than the published {old} - "
                    "Android would refuse the update")

    if problems:
        print("\nFAILED:", file=sys.stderr)
        for problem in problems:
            print(f"  - {problem}", file=sys.stderr)
        return 1

    print("\nOK: the APK is signed with the official Applix release identity "
          "and can update an existing installation.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
