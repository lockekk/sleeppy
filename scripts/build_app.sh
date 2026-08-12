#!/bin/bash
#
# Builds Sleeppy.app from the SwiftPM package.
#
#     ./scripts/build_app.sh            # universal (arm64 + x86_64)
#     VERSION=1.2.0 ./scripts/build_app.sh
#     ARCHS="arm64" ./scripts/build_app.sh    # host-only, faster for testing
#
# Output: build/Sleeppy.app — unsigned. scripts/deploy_macos.sh signs, notarizes
# and packages it.

set -euo pipefail

cd "$(dirname "$0")/.."
REPO_ROOT="$PWD"

APP_NAME="Sleeppy"

# The VERSION file is the single source of truth; the env var overrides it for
# one-off builds. Read with a default so `set -e` can't abort here on a
# checkout that is missing the file.
if [ -z "${VERSION:-}" ]; then
    VERSION="$(cat VERSION 2>/dev/null || echo)"
    VERSION="${VERSION:-0.0.0}"
fi
# CFBundleVersion has to increase with every release. Stripping the dots keeps
# it monotonic for as long as VERSION is, without a second thing to bump.
BUILD_NUMBER="${BUILD_NUMBER:-$(echo "$VERSION" | tr -d '.')}"
ARCHS="${ARCHS:-arm64 x86_64}"

BUILD_DIR="$REPO_ROOT/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"

echo "==> Building ${APP_NAME} ${VERSION} (${ARCHS})"

arch_flags=()
for arch in $ARCHS; do
    arch_flags+=(--arch "$arch")
done

swift build -c release "${arch_flags[@]}"

# A multi-arch build lands in .build/apple/Products/Release; a single-arch one
# lands in the triple-specific directory `--show-bin-path` reports.
if [ "$(echo "$ARCHS" | wc -w)" -gt 1 ]; then
    BIN_DIR="$REPO_ROOT/.build/apple/Products/Release"
else
    BIN_DIR="$(swift build -c release "${arch_flags[@]}" --show-bin-path)"
fi
EXECUTABLE="$BIN_DIR/$APP_NAME"

if [ ! -f "$EXECUTABLE" ]; then
    echo "Error: no executable at $EXECUTABLE" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$REPO_ROOT/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$REPO_ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_BUNDLE/Contents/Info.plist"

# Ad-hoc sign so the bundle actually launches. Apple Silicon refuses to exec an
# unsigned Mach-O outright ("Launchd job spawn failed", POSIX 163), and copying
# the executable into the bundle invalidates the signature SwiftPM gave it.
# deploy_macos.sh re-signs over this with Developer ID.
#
# ENTITLEMENTS is how a sandboxed test build is made:
#     ENTITLEMENTS=Resources/SleeppyMAS.entitlements ./scripts/build_app.sh
sign_args=(--force --sign -)
if [ -n "${ENTITLEMENTS:-}" ]; then
    if [ ! -f "$ENTITLEMENTS" ]; then
        echo "Error: no entitlements file at $ENTITLEMENTS" >&2
        exit 1
    fi
    echo "==> Signing with $ENTITLEMENTS"
    sign_args+=(--entitlements "$ENTITLEMENTS")
fi
codesign "${sign_args[@]}" "$APP_BUNDLE"

echo "==> Built $APP_BUNDLE"
lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME" | sed 's/^/    architectures: /'
