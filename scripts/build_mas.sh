#!/bin/bash
#
# Builds and signs Sleeppy as a Mac App Store submission package.
#
#     ./scripts/build_mas.sh                       # auto-detect identities
#     PROFILE=~/Downloads/Sleeppy.provisionprofile ./scripts/build_mas.sh
#     SKIP_PROFILE=1 ./scripts/build_mas.sh        # pipeline check only, NOT submittable
#
# Output: build/Sleeppy.pkg — upload with Transporter, or with
#
#     xcrun altool --upload-app -f build/Sleeppy.pkg -t macos \
#         --apiKey <key-id> --apiIssuer <issuer-id>
#
# This is deliberately not scripted here: it needs App Store Connect
# credentials, and an upload is not a thing to do as a side effect of a build.
#
# Why this is separate from deploy_macos.sh, which is the Developer ID path:
# different certificate (Apple Distribution, not Developer ID), different
# entitlements (sandboxed), different container (a signed .pkg, not a DMG), and
# no notarization step — App Review does that itself. The two share nothing but
# the compile, so they are two scripts rather than one with a mode flag.

set -euo pipefail

cd "$(dirname "$0")/.."
REPO_ROOT="$PWD"

APP_NAME="Sleeppy"
BUNDLE_ID="com.lockekk.sleeppy"
BUILD_DIR="$REPO_ROOT/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
PKG_PATH="$BUILD_DIR/${APP_NAME}.pkg"
SANDBOX_ENTITLEMENTS="$REPO_ROOT/Resources/SleeppyMAS.entitlements"

APP_IDENTITY="${APP_IDENTITY:-}"
INSTALLER_IDENTITY="${INSTALLER_IDENTITY:-}"
PROFILE="${PROFILE:-}"

# ---------------------------------------------------------------- identity ---
#
# Both certificates come from the same team, and the team ID is read back off
# the certificate rather than configured, so there is one less thing to keep in
# sync — and no developer's legal name lands in the repository.

find_identity() {
    security find-identity -v -p codesigning \
        | grep "$1" | head -n 1 | awk -F '"' '{print $2}'
}

if [ -z "$APP_IDENTITY" ]; then
    APP_IDENTITY="$(find_identity "Apple Distribution")"
fi
if [ -z "$INSTALLER_IDENTITY" ]; then
    # Installer certificates are not codesigning identities, so this list is
    # the unfiltered one.
    INSTALLER_IDENTITY="$(security find-identity -v \
        | grep "3rd Party Mac Developer Installer" | head -n 1 | awk -F '"' '{print $2}')"
fi

if [ -z "$APP_IDENTITY" ] || [ -z "$INSTALLER_IDENTITY" ]; then
    cat >&2 <<'EOF'
Error: a Mac App Store build needs two certificates in the keychain.

    Apple Distribution                    signs the app
    3rd Party Mac Developer Installer     signs the .pkg

Both come from https://developer.apple.com/account/resources/certificates and
need a paid Apple Developer Program membership. Override the lookup with:

    APP_IDENTITY="Apple Distribution: ..." \
    INSTALLER_IDENTITY="3rd Party Mac Developer Installer: ..." \
        ./scripts/build_mas.sh
EOF
    exit 1
fi

# "Apple Distribution: Some Name (TEAMID)" -> TEAMID
TEAM_ID="$(echo "$APP_IDENTITY" | sed -nE 's/.*\(([A-Z0-9]{10})\)$/\1/p')"
if [ -z "$TEAM_ID" ]; then
    echo "Error: could not read a team ID out of '$APP_IDENTITY'." >&2
    exit 1
fi

echo "==> Signing as team $TEAM_ID"

# ----------------------------------------------------------------- profile ---
#
# Unlike the Developer ID build, this one genuinely needs a provisioning
# profile inside the bundle: the App Store's copy of gatekeeping checks that
# the profile's application-identifier matches the signature's, and a build
# without one is rejected at upload rather than at review.

# A profile is matched by the identity it grants, never by being the newest file
# in the folder. Xcode's profile directory accumulates one per app across every
# project on the machine, and picking the wrong one produces a package that
# builds and signs cleanly, then fails at upload complaining about something
# else. Refusing here is the cheaper error.
WANT_APP_ID="$TEAM_ID.$BUNDLE_ID"

# Two spellings, because Apple uses both. A Mac App Store profile carries a bare
# `application-identifier`; the `com.apple.`-prefixed form turns up on other
# profile types. Looking for only the prefixed one made every valid Mac profile
# read as <unreadable>, which the caller then reported as a mismatch — an
# extraction bug wearing the costume of a wrong download.
profile_app_id() {
    local plist
    plist="$(security cms -D -i "$1" 2>/dev/null)" || return 0
    local key
    for key in "application-identifier" "com\\.apple\\.application-identifier"; do
        local value
        value="$(printf '%s' "$plist" \
            | plutil -extract "Entitlements.$key" raw - 2>/dev/null)" || continue
        if [ -n "$value" ]; then
            printf '%s' "$value"
            return 0
        fi
    done
    return 0
}

# Where the profile is kept when nobody says otherwise. BUILD.md tells you to
# put it here, so looking here means the documented setup needs no PROFILE= at
# all — and the build stops depending on which volume happens to be mounted.
DEFAULT_PROFILE_DIR="$HOME/.config/sleeppy"

if [ -z "$PROFILE" ] && [ -z "${SKIP_PROFILE:-}" ]; then
    # Both locations are searched by what the profile *grants*, never by being
    # the newest file. Xcode's folder in particular accumulates one per app
    # across every project on the machine.
    XCODE_PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
    while IFS= read -r candidate; do
        [ -n "$candidate" ] || continue
        if [ "$(profile_app_id "$candidate")" = "$WANT_APP_ID" ]; then
            PROFILE="$candidate"
            echo "==> Using profile $candidate"
            break
        fi
    done <<< "$(ls -t "$DEFAULT_PROFILE_DIR"/*.provisionprofile \
                      "$DEFAULT_PROFILE_DIR"/*.mobileprovision \
                      "$XCODE_PROFILES"/*.provisionprofile 2>/dev/null || true)"
fi

# An explicitly given profile is held to the same test — passing the wrong path
# is at least as easy as having the wrong one lying around.
if [ -n "$PROFILE" ] && [ -f "$PROFILE" ]; then
    found_app_id="$(profile_app_id "$PROFILE")"
    if [ "$found_app_id" != "$WANT_APP_ID" ]; then
        cat >&2 <<EOF
Error: that provisioning profile is for a different app.

    profile:  $PROFILE
    grants:   ${found_app_id:-<unreadable>}
    needed:   $WANT_APP_ID

EOF
        exit 1
    fi
    echo "==> Profile grants $found_app_id"
fi

if [ -z "$PROFILE" ] && [ -z "${SKIP_PROFILE:-}" ]; then
    cat >&2 <<EOF
Error: no provisioning profile.

Create one at https://developer.apple.com/account/resources/profiles:

    1. Register an App ID for $BUNDLE_ID (no capabilities needed — the
       sandbox is not one).
    2. New profile, type "Mac App Store Connect" / Mac App Distribution,
       against that App ID and your Apple Distribution certificate.
    3. Download it to $DEFAULT_PROFILE_DIR, which this script searches:

           mkdir -p $DEFAULT_PROFILE_DIR && chmod 700 $DEFAULT_PROFILE_DIR
           mv ~/Downloads/*.provisionprofile $DEFAULT_PROFILE_DIR/

       Or point at it explicitly, from anywhere:

           PROFILE=/path/to/Sleeppy.provisionprofile ./scripts/build_mas.sh

To exercise the rest of this script without one — which produces a package
that will NOT upload — run with SKIP_PROFILE=1.
EOF
    exit 1
fi

if [ -n "$PROFILE" ] && [ ! -f "$PROFILE" ]; then
    echo "Error: no provisioning profile at $PROFILE" >&2
    exit 1
fi

# ------------------------------------------------------------------- build ---
#
# Universal, always. A store build is downloaded by machines this developer does
# not own, so the host-arch shortcut that the test builds allow has no place
# here.

# STORE=1 drops the pmset and Apple event rungs from the binary. The sandbox
# could not reach either one, so nothing is lost; what is gained is a bundle
# whose contents match what its Info.plist and entitlements claim — no compiled
# Apple event under a plist with NSAppleEventsUsageDescription stripped, and no
# sandboxed GUI app spawning /usr/bin/pmset. docs/SHIPPING.md §3.4, §3.5.
echo "==> Building universal release"
STORE=1 ARCHS="arm64 x86_64" "$REPO_ROOT/scripts/build_app.sh"

# ------------------------------------------------------------- Info.plist ----
#
# Two changes the store build needs and the direct build does not:
#
# LSApplicationCategoryType is required for submission — the upload is refused
# without it, which is a slow way to find out.
#
# NSAppleEventsUsageDescription comes out. It exists for AppleScriptSleeper,
# the last rung of the fallback chain, and that rung cannot run here: sending
# an Apple event from the sandbox needs an automation entitlement that
# Resources/SleeppyMAS.entitlements deliberately does not carry. A usage string
# for permission the app can never ask for is a question at review with no good
# answer.

PLIST="$APP_BUNDLE/Contents/Info.plist"
echo "==> Adjusting Info.plist for the store"
/usr/libexec/PlistBuddy -c "Add :LSApplicationCategoryType string public.app-category.utilities" \
    "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :LSApplicationCategoryType public.app-category.utilities" "$PLIST"
/usr/libexec/PlistBuddy -c "Delete :NSAppleEventsUsageDescription" "$PLIST" 2>/dev/null || true
echo "    category:    public.app-category.utilities"
echo "    removed:     NSAppleEventsUsageDescription"

# -------------------------------------------------------------- entitlements --
#
# Resources/SleeppyMAS.entitlements is the sandbox claim and nothing else, which
# is what makes it usable for the unsigned test builds that run/run_task.sh
# produces. A submission additionally has to claim the identity the profile
# grants, so those two keys are derived here from the certificate rather than
# checked in — they are team-specific, and a stale copy in the repository would
# fail in a way that points at the wrong thing.

DERIVED_ENTITLEMENTS="$BUILD_DIR/SleeppyMAS-signed.entitlements"
cp "$SANDBOX_ENTITLEMENTS" "$DERIVED_ENTITLEMENTS"
/usr/libexec/PlistBuddy \
    -c "Add :com.apple.application-identifier string $TEAM_ID.$BUNDLE_ID" \
    -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
    "$DERIVED_ENTITLEMENTS" >/dev/null

echo "==> Entitlements"
/usr/libexec/PlistBuddy -c "Print" "$DERIVED_ENTITLEMENTS" | sed 's/^/    /'

# ------------------------------------------------------------------- sign ---

if [ -n "$PROFILE" ]; then
    echo "==> Embedding $(basename "$PROFILE")"
    cp "$PROFILE" "$APP_BUNDLE/Contents/embedded.provisionprofile"
else
    echo "==> WARNING: no embedded.provisionprofile — this package will NOT upload."
fi

# No --options runtime here. The hardened runtime is a Developer ID/notarization
# requirement; a store build is sandboxed instead, and Xcode does not enable it
# for App Store submissions either.
echo "==> Signing the app"
codesign --force --sign "$APP_IDENTITY" \
    --entitlements "$DERIVED_ENTITLEMENTS" \
    --timestamp \
    "$APP_BUNDLE"

# ------------------------------------------------------------------ verify ---
#
# Checked here rather than trusted, because every one of these is a rejection
# that would otherwise arrive hours later by email.

echo "==> Verifying the signature"
codesign --verify --strict --verbose=2 "$APP_BUNDLE" 2>&1 | sed 's/^/    /'

entitlement_dump="$(codesign -d --entitlements - "$APP_BUNDLE" 2>&1)"
for key in "com.apple.security.app-sandbox" "com.apple.application-identifier"; do
    if ! echo "$entitlement_dump" | grep -q "$key"; then
        echo "Error: signed bundle is missing $key" >&2
        exit 1
    fi
done
echo "    entitlements: sandbox + application-identifier present"

# Captured before grepping rather than piped into it: `grep -q` stops reading at
# the first match, codesign takes a SIGPIPE for it, and `pipefail` then reports
# a passing check as a failure.
signature_dump="$(codesign -dvv "$APP_BUNDLE" 2>&1)"
if ! echo "$signature_dump" | grep -q "Authority=Apple Distribution"; then
    echo "Error: bundle is not signed by an Apple Distribution certificate." >&2
    exit 1
fi
echo "    authority:    Apple Distribution"

# --------------------------------------------------------------- package ----
#
# productbuild wraps the app in the installer package the store expects, and
# signs it with the installer certificate — a different cert from the one that
# signed the app, which is the step most easily got wrong.

echo "==> Packaging"
rm -f "$PKG_PATH"
productbuild --component "$APP_BUNDLE" /Applications \
    --sign "$INSTALLER_IDENTITY" \
    "$PKG_PATH"

echo "==> Verifying the package"
pkgutil --check-signature "$PKG_PATH" | sed 's/^/    /'

echo ""
echo "==> Built $PKG_PATH"
ls -lh "$PKG_PATH" | awk '{print "    size: " $5}'
if [ -z "$PROFILE" ]; then
    echo ""
    echo "    NOT SUBMITTABLE: built with SKIP_PROFILE. See the profile step above."
fi
