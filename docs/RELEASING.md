# Releasing Applix

A release is a git tag (`vX.Y.Z`). Pushing the tag runs
[`.github/workflows/release.yml`](../.github/workflows/release.yml), which builds the APKs and
publishes them as a GitHub Release.

## The official signing identity — do not replace it

Every published Applix APK has been signed by the same certificate since the first
release (v0.1.0, 2026-10-19):

| | |
| --- | --- |
| Subject | `CN=Applix, O=Konprostart, C=NL` (self-signed) |
| SHA-256 | `4B:C6:96:17:04:29:FD:83:2D:53:FB:D3:40:DA:9B:13:1A:A4:BB:CF:47:3D:5B:E1:80:41:84:A6:A3:F8:A8:34` |
| SHA-1 | `61:73:91:F5:17:CF:8E:76:19:19:F2:D4:CB:5C:0B:6B:53:C7:1A:7A` |
| Validity | 2026-10-18 → 2054-03-06 |
| Key | RSA 2048, PKCS#12, alias `applix` |

The fingerprint is pinned in [`tools/release_identity.py`](../tools/release_identity.py).

Android identifies an installed app by this certificate, so:

1. **Never generate a replacement release key.** A new certificate means no existing
   installation can ever be updated again — only uninstalled, together with the
   user's projects.
2. **Never rotate, overwrite, delete or print the four secrets.** They are the only
   copy of the private key.
3. **Never publish a debug-signed APK.** Without `key.properties`, Gradle falls back
   to the Android debug key.
4. **Never publish an APK whose certificate has not been verified.**

Verify any APK before publishing it:

```bash
python3 tools/verify_apk.py --apk Applix-0.9.15-container.apk \
  --package com.konprostart.applix
```

It fails unless the certificate is the official one, the `applicationId` is
unchanged, and the APK carries a valid v2 signature. On a phone, the installed
signer must show the same SHA-256:

```bash
adb shell pm dump com.konprostart.applix | grep -A2 "signatures"
```

**Backup status.** The private key exists *only* as the four GitHub Actions
secrets. No copy has been found in the repository, its history, CI artifacts,
gists or any workspace directory, and GitHub secrets are write-only. An
independent backup must be made from the original `applix-release.p12`, created
once on a machine that is no longer available.

## One-time setup: signing key and secrets

The container APK is signed with a dedicated release key. The key never enters the repository —
it lives only in GitHub Actions secrets.

**1. Generate the key** (on your computer, once):

```bash
keytool -genkeypair -v \
  -keystore applix-release.p12 \
  -storetype PKCS12 \
  -alias applix \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -storepass 'YOUR_PASSWORD' \
  -dname "CN=Applix, O=Konprostart, C=NL"
```

Use **one password** for the keystore and the key — modern `keytool` creates a PKCS12 keystore,
where the key password must equal the store password. If you really need two different
passwords, use `-storetype JKS -keypass 'YOUR_KEY_PASSWORD'` and set `storeType=JKS` in
`key.properties`.

**2. Keep a backup.** This key is the app's identity: if you lose it, you can never ship an
update for an already installed Applix. Store it outside the repo (password manager, offline
drive) — not in git, not in cloud sync.

**3. Add the four GitHub secrets** (repository → Settings → Secrets and variables → Actions):

```bash
gh secret set APPLIX_KEYSTORE_BASE64   < base64.applix-release.p12
gh secret set APPLIX_KEYSTORE_PASSWORD < <(printf '%s' 'YOUR_PASSWORD')
gh secret set APPLIX_KEY_ALIAS         < <(printf '%s' 'applix')
gh secret set APPLIX_KEY_PASSWORD      < <(printf '%s' 'YOUR_PASSWORD')
```

where `base64.applix-release.p12` is the base64 encoding of the keystore file:

```bash
base64 -w0 applix-release.p12 > base64.applix-release.p12
```

macOS: `base64 < applix-release.p12 | tr -d '\n' > base64.applix-release.p12`

Without these secrets the release workflow fails on purpose — a release is never published with
a debug signature.

## Cutting a release

**1. Bump the version.** Edit the `VERSION` file at the repo root:

```
0.9.16
```

Format: `<major>.<minor>.<patch>`. The Android `versionCode` is derived from it
(`major * 100000000 + minor * 100000 + patch`), so every published APK must have a
**higher** semantic version than the previous one — 0.9.15 is `900015`, one above
0.9.14's `900014`. Android refuses an update with a lower version code.

**2. Sync the version everywhere:**

```bash
python3 tools/sync_version.py
```

This updates `src/container_app/pubspec.yaml`, both shell templates and
`src/container_app/lib/version.dart`. Commit the changes — CI fails if they drift.

**3. Update the changelog.** In `CHANGELOG.md`, move the entries under `## [Unreleased]` into a
new section:

```markdown
## [0.1.1] - 2026-10-20
```

`python3 tools/changelog.py --check` verifies that the current version has a section.

**4. Commit, tag and push:**

```bash
git add -A
git commit -m "release: v0.1.0"
git tag v0.1.0
git push origin main
git push origin v0.1.0
```

**5. Watch the release.** The workflow appears under Actions → `release`. It verifies the tag
against `VERSION`, checks that the tag is on `main`, validates the changelog, builds the shell
templates and the container app, signs the container APK with the release key, and publishes:

- `Applix-<version>-container.apk` — the signed Applix app
- `Applix-<version>-shell-full.apk` — full bridge shell template
- `Applix-<version>-shell-web.apk` — web-only shell template

If anything fails, delete the tag (`git push origin :refs/tags/v0.1.0`), fix the problem, and
push the tag again.

## What CI checks on every push

| Check | Script |
| --- | --- |
| Version metadata in sync | `python3 tools/sync_version.py --check` |
| Changelog documents the current version | `python3 tools/changelog.py --check` |
| Bridge index matches `SPEC.md` | `python3 tools/gen_bridge_index.py --check` |
| Container unit tests | `flutter test` in `src/container_app` |

## Local release build

```bash
./build.sh
```

Builds locally with a debug signature unless `src/container_app/key.properties` exists
(see README → Signing). The output is `bin/Applix.apk`.
