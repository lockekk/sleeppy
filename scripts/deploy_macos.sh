#!/bin/bash
#
# Builds, signs, notarizes and packages Sleeppy as a distributable DMG.
#
#     ./scripts/deploy_macos.sh                     # auto-detect identity
#     IDENTITY="Developer ID Application: ..." ./scripts/deploy_macos.sh
#     ALLOW_UNNOTARIZED=1 ./scripts/deploy_macos.sh # local testing only
#
# Notarization credentials come from a notarytool keychain profile, created once:
#
#     xcrun notarytool store-credentials "sleeppy-notary" \
#         --apple-id <your-apple-id> --team-id <your-team-id>
#
# Set NOTARY_PROFILE to use a different one.
#
# Sleeppy has no nested code and no entitlement that needs a provisioning
# profile — Apple events are permitted by the certificate alone — so there is
# nothing to sign inside-out. Certificate + hardened runtime + notarization is
# the whole story. ENTITLEMENTS overrides the file used.

set -euo pipefail

cd "$(dirname "$0")/.."
REPO_ROOT="$PWD"

APP_NAME="Sleeppy"
VOLUME_NAME="Sleeppy"
BUILD_DIR="$REPO_ROOT/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
DMG_PATH="$BUILD_DIR/${APP_NAME}.dmg"

IDENTITY="${IDENTITY:-${1:-}}"
NOTARY_PROFILE="${NOTARY_PROFILE:-sleeppy-notary}"
NOTARY_TEAM_ID="${NOTARY_TEAM_ID:-}"

# ---------------------------------------------------------------- identity ---

if [ -z "$IDENTITY" ]; then
    echo "==> No identity given, looking for a Developer ID Application cert"
    IDENTITY=$(security find-identity -v -p codesigning \
        | grep "Developer ID Application" | head -n 1 | awk -F '"' '{print $2}')
fi

if [ -z "$IDENTITY" ]; then
    cat >&2 <<'EOF'
Error: no "Developer ID Application" certificate found in the keychain.

A distributable Mac app needs one; it comes from
https://developer.apple.com/account/resources/certificates (Apple Developer
Program membership required).

    IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/deploy_macos.sh
EOF
    exit 1
fi

if ! security find-identity -v -p codesigning | grep -qF "$IDENTITY"; then
    echo "Error: signing identity '$IDENTITY' is not in the keychain." >&2
    exit 1
fi
echo "==> Signing identity: $IDENTITY"

# ------------------------------------------------------------------- build ---

"$REPO_ROOT/scripts/build_app.sh"

# -------------------------------------------------------------------- sign ---

echo "==> Signing $APP_BUNDLE"
# --options=runtime is the hardened runtime, which notarization requires.
# --timestamp gets a secure timestamp from Apple, which it also requires.
# The entitlements permit Apple events, which the hardened runtime blocks by
# default — needed only by the fallback sleep route, and harmless until it runs.
ENTITLEMENTS="${ENTITLEMENTS:-$REPO_ROOT/Resources/Sleeppy.entitlements}"
codesign --force --options=runtime --timestamp \
    --entitlements "$ENTITLEMENTS" \
    --sign "$IDENTITY" "$APP_BUNDLE"

echo "==> Verifying signature"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

# --------------------------------------------------------------- notarize ---

# notarytool exits 0 whenever a submission *completes*, including one Apple
# rejected ("status: Invalid"). Reading the verdict off the status line is the
# only way to tell an accepted build from a rejected one.
notarize() {
    local artifact="$1" out rc
    if [ -n "$NOTARY_PROFILE" ]; then
        out=$(xcrun notarytool submit "$artifact" \
            --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) && rc=0 || rc=$?
    elif [ -n "${NOTARY_APPLE_ID:-}" ] && [ -n "${NOTARY_PASSWORD:-}" ]; then
        out=$(xcrun notarytool submit "$artifact" \
            --apple-id "$NOTARY_APPLE_ID" \
            --password "$NOTARY_PASSWORD" \
            --team-id "$NOTARY_TEAM_ID" --wait 2>&1) && rc=0 || rc=$?
    else
        return 2
    fi

    echo "$out"
    if [ "$rc" -ne 0 ] || ! printf '%s' "$out" | grep -q "status: Accepted"; then
        local submission_id
        submission_id=$(printf '%s' "$out" | awk '/ id: /{print $2; exit}')
        echo "Error: notarization did not come back Accepted." >&2
        if [ -n "$submission_id" ]; then
            echo "    Why: xcrun notarytool log $submission_id --keychain-profile \"$NOTARY_PROFILE\"" >&2
        fi
        return 1
    fi
    return 0
}

notary_credentials_help() {
    cat >&2 <<EOF
    Create the keychain profile once with:
        xcrun notarytool store-credentials "$NOTARY_PROFILE" \\
            --apple-id <your-apple-id> --team-id <your-team-id>
    (the password it asks for is an app-specific password from
    https://account.apple.com, not your Apple ID password)

    Set ALLOW_UNNOTARIZED=1 to build an unnotarized DMG anyway.
EOF
}

NOTARIZED=0
if [ "${ALLOW_UNNOTARIZED:-}" = "1" ]; then
    # Honoured before the submit, so it works whatever the reason notarization
    # can't run: no keychain profile, an offline moment, or no credentials.
    echo "⚠️  ALLOW_UNNOTARIZED=1 — skipping notarization. The app is Developer ID"
    echo "    signed but trips Gatekeeper on first launch. Local testing only."
else
    echo "==> Notarizing the app (this takes a few minutes)"
    APP_ZIP="$BUILD_DIR/${APP_NAME}-notarize.zip"
    rm -f "$APP_ZIP"
    ditto -c -k --keepParent "$APP_BUNDLE" "$APP_ZIP"

    set +e
    notarize "$APP_ZIP"
    notary_status=$?
    set -e
    rm -f "$APP_ZIP"

    case "$notary_status" in
        0)
            echo "==> Stapling the app"
            xcrun stapler staple "$APP_BUNDLE"
            NOTARIZED=1
            ;;
        2)
            echo "Error: no notary credentials (set NOTARY_PROFILE, or NOTARY_APPLE_ID" >&2
            echo "    + NOTARY_PASSWORD + NOTARY_TEAM_ID)." >&2
            notary_credentials_help
            exit 1
            ;;
        *)
            echo "Error: notarization failed — see the notarytool output above." >&2
            notary_credentials_help
            exit 1
            ;;
    esac
fi

# Informational: fails until the app is both notarized and stapled.
spctl --assess --type execute --verbose "$APP_BUNDLE" || true

# --------------------------------------------------------------------- dmg ---

echo "==> Building $DMG_PATH"
rm -f "$DMG_PATH"

make_plain_dmg() {
    local staging
    staging=$(mktemp -d)
    cp -R "$APP_BUNDLE" "$staging/"
    ln -s /Applications "$staging/Applications"
    hdiutil create -volname "$VOLUME_NAME" -srcfolder "$staging" \
        -format UDZO -ov "$DMG_PATH"
    local rc=$?
    rm -rf "$staging"
    return $rc
}

# create-dmg lays the window out through Finder/AppleScript, which needs an Aqua
# GUI session — over SSH or in CI that call times out ("AppleEvent timed out").
# Falling back to a plain hdiutil image keeps headless builds working: same app,
# same Applications drop-link, just no custom icon layout.
if [ "$(launchctl managername 2>/dev/null)" = "Aqua" ] && command -v create-dmg >/dev/null 2>&1; then
    create-dmg \
        --volname "$VOLUME_NAME" \
        --window-pos 200 120 \
        --window-size 600 400 \
        --icon-size 128 \
        --icon "${APP_NAME}.app" 160 185 \
        --app-drop-link 440 185 \
        --no-internet-enable \
        "$DMG_PATH" "$APP_BUNDLE" \
    || {
        echo "⚠️  create-dmg failed under a GUI session — falling back to hdiutil."
        make_plain_dmg
    }
else
    echo "==> No Aqua session or no create-dmg — building a plain DMG."
    make_plain_dmg
fi

[ -f "$DMG_PATH" ] || { echo "Error: DMG creation failed." >&2; exit 1; }

echo "==> Signing the DMG"
codesign --force --sign "$IDENTITY" "$DMG_PATH"
codesign --verify --verbose=2 "$DMG_PATH"

if [ "$NOTARIZED" -eq 1 ]; then
    echo "==> Notarizing the DMG"
    if notarize "$DMG_PATH"; then
        echo "==> Stapling the DMG"
        xcrun stapler staple "$DMG_PATH"
    else
        echo "Error: DMG notarization failed." >&2
        exit 1
    fi
fi

echo
if [ "$NOTARIZED" -eq 1 ]; then
    echo "✅ $DMG_PATH is signed, notarized and ready to distribute."
else
    echo "⚠️  $DMG_PATH is signed but NOT notarized (ALLOW_UNNOTARIZED=1)."
    echo "    It trips Gatekeeper on every Mac except this one. Do not distribute it."
fi
