#!/bin/bash
# Build, sign, package, notarize and staple TouchBar Control for direct distribution.
#
# Requires:
#   - A "Developer ID Application" certificate in the login keychain
#   - A notarytool keychain profile stored with:
#       xcrun notarytool store-credentials "touchbar-notary" \
#         --team-id N9HG25YR8L --apple-id <your Apple ID>
#     (create an app-specific password at https://appleid.apple.com first)
#
# Usage:
#   Scripts/distribute.sh [--identity "<Developer ID Application: ...>"]
#                         [--profile touchbar-notary] [--skip-notarize]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="TouchBar Control"
EXECUTABLE="TouchBarControl"
BUNDLE_ID="com.enix.touchbarcontrol"
TEAM_ID="N9HG25YR8L"
DIST_DIR="$ROOT/dist"
APP="$DIST_DIR/$APP_NAME.app"

IDENTITY=""
PROFILE="${NOTARY_PROFILE:-touchbar-notary}"
SKIP_NOTARIZE=0

usage() {
    cat <<EOF
Usage: Scripts/distribute.sh [options]

Builds a universal (arm64 + x86_64) release of $APP_NAME, signs it with a
Developer ID Application certificate (hardened runtime + secure timestamp),
notarizes it with Apple, staples the tickets, and writes the distributable
files to dist/:

  dist/$APP_NAME.app
  dist/${EXECUTABLE}-<version>.zip
  dist/${EXECUTABLE}-<version>.dmg

Options:
  --identity <name>   Signing identity. Defaults to the first
                      "Developer ID Application: ..." identity in the keychain.
  --profile <name>    notarytool keychain profile (default: $PROFILE
                      or \$NOTARY_PROFILE).
  --skip-notarize     Sign and package only; do not submit to Apple. For local
                      testing (accepts any signing identity, e.g. Apple Distribution).
  -h, --help          Show this help.

Store notarization credentials once (prompts for an app-specific password):
  xcrun notarytool store-credentials "$PROFILE" --team-id $TEAM_ID --apple-id <your Apple ID>
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --identity)
            [ $# -ge 2 ] || { echo "error: --identity needs a value" >&2; exit 2; }
            IDENTITY="$2"
            shift 2
            ;;
        --profile)
            [ $# -ge 2 ] || { echo "error: --profile needs a value" >&2; exit 2; }
            PROFILE="$2"
            shift 2
            ;;
        --skip-notarize)
            SKIP_NOTARIZE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

# --- Resolve signing identity -------------------------------------------------

if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' \
        | head -n 1)"
fi

if [ -z "$IDENTITY" ]; then
    cat >&2 <<EOF
error: no "Developer ID Application" signing identity found in the keychain.

Create one first:
  Xcode → Settings… → Accounts → select team $TEAM_ID → Manage Certificates… → "+" → Developer ID Application
(or developer.apple.com → Certificates → + → Developer ID Application), then re-run.

For a local packaging test with another identity:
  Scripts/distribute.sh --identity "Apple Distribution: GuanYuan Yu (N9HG25YR8L)" --skip-notarize
EOF
    exit 2
fi

if [ "$SKIP_NOTARIZE" -eq 0 ]; then
    case "$IDENTITY" in
        "Developer ID Application:"*) ;;
        *)
            echo "error: notarization requires a 'Developer ID Application: …' identity (got: $IDENTITY)." >&2
            echo "       Use --skip-notarize for a local test build." >&2
            exit 2
            ;;
    esac

    if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
        cat >&2 <<EOF
error: notarization profile "$PROFILE" was not found or is not valid.

Store credentials once (create an app-specific password at https://appleid.apple.com):
  xcrun notarytool store-credentials "$PROFILE" --team-id $TEAM_ID --apple-id <your Apple ID>
EOF
        exit 3
    fi
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
ZIP="$DIST_DIR/${EXECUTABLE}-${VERSION}.zip"
DMG="$DIST_DIR/${EXECUTABLE}-${VERSION}.dmg"

# --- Build universal release and assemble the app bundle ---------------------

echo "==> Building universal release (arm64 + x86_64)"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

rm -rf "$DIST_DIR"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
for lproj in Resources/*.lproj; do
    [ -d "$lproj" ] && cp -R "$lproj" "$APP/Contents/Resources/"
done

# --- Sign with hardened runtime + secure timestamp ---------------------------

echo "==> Signing with: $IDENTITY"
codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    --identifier "$BUNDLE_ID" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
lipo -info "$APP/Contents/MacOS/$EXECUTABLE"

# --- Packaging helpers --------------------------------------------------------

package_zip() {
    echo "==> Creating $ZIP"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
}

package_dmg() {
    echo "==> Creating $DMG"
    local stage="$DIST_DIR/.dmg-stage"
    rm -rf "$stage" "$DMG"
    mkdir -p "$stage"
    ditto "$APP" "$stage/$APP_NAME.app"
    ln -s /Applications "$stage/Applications"
    hdiutil create -volname "$APP_NAME" -srcfolder "$stage" -ov -format UDZO "$DMG" >/dev/null
    rm -rf "$stage"
    codesign --force --timestamp --sign "$IDENTITY" "$DMG"
}

notarize() {
    local path="$1" label="$2"
    local json id status errfile log
    errfile="$DIST_DIR/notary-${label}-submit.err"
    log="$DIST_DIR/notary-${label}.log.json"

    echo "==> Notarizing $label ($(basename "$path")) — Apple usually takes 1–5 minutes"
    if ! json="$(xcrun notarytool submit "$path" --keychain-profile "$PROFILE" --wait --output-format json 2>"$errfile")"; then
        cat "$errfile" >&2
        rm -f "$errfile"
        echo "error: notarytool submit failed for $label." >&2
        exit 1
    fi
    rm -f "$errfile"

    id="$(printf '%s' "$json" | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin).get("id",""))')"
    status="$(printf '%s' "$json" | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin).get("status",""))')"
    echo "    submission ${id:-?}: ${status:-unknown}"

    if [ "$status" != "Accepted" ]; then
        xcrun notarytool log "$id" --keychain-profile "$PROFILE" >"$log" 2>&1 || true
        echo "error: notarization of $label failed (status: ${status:-unknown})." >&2
        echo "       Apple's issue log: $log" >&2
        /usr/bin/python3 - "$log" <<'PY' 2>/dev/null || true
import json, sys
try:
    data = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
issues = data.get("issues") or []
for issue in issues[:10]:
    print("       -", issue.get("message", issue), file=sys.stderr)
PY
        exit 1
    fi
}

# --- Notarize, staple, package -------------------------------------------------

if [ "$SKIP_NOTARIZE" -eq 1 ]; then
    echo "==> Skipping notarization (--skip-notarize)"
    package_zip
    package_dmg
    echo
    echo "==> Done (NOT notarized — for local testing only). Artifacts in dist/:"
    ls -lh "$ZIP" "$DMG" | awk '{print "    " $5 "  " $9}'
    shasum -a 256 "$ZIP" "$DMG" | awk '{print "    " $1 "  " $2}'
    exit 0
fi

# 1. Notarize the app (submitted as a zip), then staple the ticket into the app.
UPLOAD_ZIP="$DIST_DIR/.notarize-app.zip"
echo "==> Zipping app for notarization"
ditto -c -k --keepParent "$APP" "$UPLOAD_ZIP"
notarize "$UPLOAD_ZIP" "app"
rm -f "$UPLOAD_ZIP"

echo "==> Stapling the app"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

# 2. Package the stapled app (zip + dmg), then notarize and staple the dmg.
package_zip
package_dmg
notarize "$DMG" "dmg"

echo "==> Stapling the disk image"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

# --- Gatekeeper verification ---------------------------------------------------

echo "==> Verifying with Gatekeeper"
spctl --assess --type execute --verbose=4 "$APP"
spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG"

echo
echo "==> Done. Distributable artifacts in dist/:"
ls -lh "$APP" "$ZIP" "$DMG" >/dev/null 2>&1 || true
ls -lh "$ZIP" "$DMG" | awk '{print "    " $5 "  " $9}'
shasum -a 256 "$ZIP" "$DMG" | awk '{print "    " $1 "  " $2}'
