"""The official Applix release signing identity - pinned in one place.

Every published Applix APK is signed by the certificate below. It has been in
use since the very first release (v0.1.0, 2026-10-19) and the private key lives
only in the four GitHub Actions secrets:

    APPLIX_KEYSTORE_BASE64
    APPLIX_KEYSTORE_PASSWORD
    APPLIX_KEY_ALIAS
    APPLIX_KEY_PASSWORD

Rules that must not be broken:

  * The identity is never replaced, rotated or re-generated. Android identifies
    an installed app by its signing certificate; a new certificate means every
    existing installation can never be updated again, only uninstalled (and the
    user's projects are lost with it).
  * The secrets are never printed, logged, decoded into the repository or
    committed.
  * A debug key is never used for a release. A debug-signed build must never be
    named like - or published as - an official APK.

`tools/verify_apk.py` reads this file and the release workflow verifies the
built APK against it, so a signing regression fails the build instead of
shipping.
"""

# SHA-256 of the signing certificate (not the key), as printed by
# `apksigner verify --print-certs`. Compare case-insensitively; the verifier
# strips separators.
RELEASE_CERT_SHA256 = (
    "4B:C6:96:17:04:29:FD:83:2D:53:FB:D3:40:DA:9B:13:"
    "1A:A4:BB:CF:47:3D:5B:E1:80:41:84:A6:A3:F8:A8:34"
)

# SHA-1 is only for eyeballing an existing installation; never for a decision.
RELEASE_CERT_SHA1 = "61:73:91:F5:17:CF:8E:76:19:19:F2:D4:CB:5C:0B:6B:53:C7:1A:7A"

RELEASE_CERT_DN = "CN=Applix, O=Konprostart, C=NL"

# The applicationId of the container app. Published APKs must never change it.
CONTAINER_PACKAGE = "com.konprostart.applix"

# A local build (or a CI build without the secrets) falls back to the Android
# debug key. Its fingerprint differs per machine, so it is detected by its
# distinguished name instead. Such an APK is never accepted or published as an
# official release.
DEBUG_CERT_DN_MARKER = "CN=Android Debug"
