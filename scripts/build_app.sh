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

# STORE=1 compiles the App Store shape: one sleep route. AppleScriptSleeper and
# PMSetSleeper are left out of the binary entirely, along with the strings and
# symbols that go with them — `strings` finding a compiled Apple event in a
# bundle whose Info.plist declares no reason to send one is what automated
# review looks for, and both rungs are unreachable under the sandbox anyway.
# build_mas.sh sets this; a direct build keeps all three rungs so the fallbacks
# remain available outside the store.
# Seeded with a harmless flag rather than left empty: this script runs under
# `set -u`, where bash 3.2 — which is what macOS ships — treats "${empty[@]}"
# as an unbound variable and exits.
build_flags=(-c release)
SHAPE=""
if [ -n "${STORE:-}" ]; then
    build_flags+=(-Xswiftc -DSLEEPPY_STORE)
    SHAPE=" [store: one sleep route]"
fi

echo "==> Building ${APP_NAME} ${VERSION} (${ARCHS})${SHAPE}"

arch_flags=()
for arch in $ARCHS; do
    arch_flags+=(--arch "$arch")
done

swift build "${build_flags[@]}" "${arch_flags[@]}"

# Asked of SwiftPM rather than assumed: where a multi-arch build lands is up to
# the toolchain (Swift 6.4 uses .build/out, not .build/apple). The flags are
# repeated so the query describes the same build that was just made.
BIN_DIR="$(swift build "${build_flags[@]}" "${arch_flags[@]}" --show-bin-path)"
EXECUTABLE="$BIN_DIR/$APP_NAME"

if [ ! -f "$EXECUTABLE" ]; then
    echo "Error: no executable at $EXECUTABLE" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# SwiftPM adds an rpath into the toolchain that built the binary, which names
# wherever Xcode lives on this machine and exists on no other Mac. Nothing loads
# through it — every Swift library is linked by its /usr/lib/swift path — so it
# comes out before signing.
while IFS= read -r rpath; do
    echo "==> Dropping rpath $rpath"
    if ! out="$(install_name_tool -delete_rpath "$rpath" "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 2>&1)"; then
        echo "$out" >&2
        exit 1
    fi
done < <(otool -l "$APP_BUNDLE/Contents/MacOS/$APP_NAME" \
    | awk '/cmd LC_RPATH/ { getline; getline; sub(/^ *path /, ""); sub(/ \(offset [0-9]+\)$/, "")
                            if ($0 ~ /^\// && $0 !~ /^\/usr\/lib\//) print }' \
    | sort -u)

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
