#!/bin/bash
#
# Sleeppy Build & Task Runner
#
#     ./run_task.sh              # interactive menu
#     ./run_task.sh run          # or by number: ./run_task.sh 1
#
# Shippable artifacts land in outputs/, named with the version:
#
#     outputs/Sleeppy_1.0.0_macos_universal.dmg
#     outputs/Sleeppy_1.0.0_macos_universal.pkg
#     outputs/release/v1.0.0/                          what a GitHub release carries
#
# Eight tasks: build it and run it here, build the artifacts that leave this
# machine, install one of them properly, build a release's files, run the
# tests, and throw the scratch away. Everything else that used to be a task was
# a one-liner wearing a number:
#
#     swift scripts/make_icon.swift .                  regenerate the icon
#     tccutil reset AppleEvents com.lockekk.sleeppy    forget Automation consent
#     defaults write com.lockekk.sleeppy sleepMethod iokit   force a sleep route
#     build/Sleeppy.app/Contents/MacOS/Sleeppy probe   what the readers see
#
# Options, as environment variables:
#
#     SANDBOX=1     task 1 builds under App Store entitlements, still runnable
#     STORE=1       any build task drops the pmset and Apple event routes, as
#                   the store package does. Task 3 sets it for you; task 6 is
#                   the DMG of that same shape. SANDBOX=1 STORE=1 ./run_task.sh 1
#                   is the closest runnable thing to what the store receives.
#     ARCHS="..."   override the architectures a task picked for you
#     VERSION=1.1.0 override the VERSION file
#
# Architectures are not a decision you have to make. Task 1 builds for this Mac
# because that is the only machine it will ever run on; the DMG and the package
# build universal because they go to machines this developer does not own.
#
# The environment is checked once per run, scoped to what you are about to do —
# a build waits on nothing to do with certificates, and a signing task refuses
# early rather than failing twenty minutes later at upload.
#
# Given a task name, the exit status is that task's own: 0 if it worked,
# non-zero if it didn't. So `./run_task.sh test && ./run_task.sh run` does what
# it looks like it does, and CI can call this directly.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO_ROOT" || exit 1

# Set by the quit task. The menu loop reads this to decide whether to stop,
# which leaves the exit status free to mean what it normally means: whether the
# task succeeded. Overloading the status for both is how `./run_task.sh test`
# used to report a pass on a red suite.
SHOULD_QUIT=0

APP_NAME="Sleeppy"
BUNDLE_ID="com.lockekk.sleeppy"
APP_BUNDLE="build/${APP_NAME}.app"
SANDBOX_ENTITLEMENTS="Resources/SleeppyMAS.entitlements"
# Where BUILD.md tells you to keep the provisioning profile. PROFILE overrides
# it, and build_mas.sh looks in the same place, so the documented setup needs no
# environment variable at all.
STORE_PROFILE="${PROFILE:-$HOME/.config/sleeppy/${APP_NAME}_Mac_App_Store.provisionprofile}"

# ------------------------------------------------------------------ guards ---

# Two copies means two moons in the menu bar and two countdowns racing each
# other, which reads as the app being broken. Always clear the way first.
stop_running_app() {
    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        # Braced because the ellipsis follows immediately: bash takes the first
        # byte of a multibyte character to be part of the variable name, so
        # `$APP_NAME…` expands an unset name and prints loose bytes.
        echo "Quitting the running ${APP_NAME}…"
        pkill -x "$APP_NAME"
        # cfprefsd writes a quitting app's defaults back out; give it a moment
        # so a preference set right after this is not overwritten.
        sleep 1
    fi
}

# A package build leaves an Apple Distribution signature and an embedded store
# profile in build/, and macOS will not execute that: the kernel SIGKILLs it, so
# the only symptom is "Killed: 9" with no explanation and nothing in the log. It
# is correct behaviour — that signature is only valid for an app the App Store
# delivered — but it looks exactly like a crash, so say so first.
warn_if_store_build() {
    [ -f "$APP_BUNDLE/Contents/embedded.provisionprofile" ] || return 1
    echo "$APP_BUNDLE is the App Store build — it cannot run on this Mac."
    echo "An Apple Distribution signature is only valid through the store, so"
    echo "macOS kills it on launch (\"Killed: 9\"). That is expected, and the"
    echo "package in build/ is still good to upload."
    echo ""
    echo "Rebuild a runnable one:  ./run_task.sh 1"
    return 0
}

# ------------------------------------------------------------- environment ---

env_ok()   { printf "  ok       %s\n" "$1"; }
env_bad()  { printf "  MISSING  %s\n" "$1"; [ -n "${2:-}" ] && printf "           %s\n" "$2"; }

ENV_BASE_DONE=0

# Can this machine build at all. Runs once per invocation; every task needs it.
check_base() {
    [ "$ENV_BASE_DONE" = "1" ] && return 0
    ENV_BASE_DONE=1
    local problems=0

    if [ "$(uname -s)" != "Darwin" ]; then
        echo "--- ENVIRONMENT ---"
        env_bad "not macOS" "Sleeppy is AppKit and declares .macOS(.v13)."
        return 1
    fi
    command -v swift >/dev/null 2>&1 || {
        echo "--- ENVIRONMENT ---"
        env_bad "swift not found" "Install Xcode 15+ or the command line tools."
        problems=$((problems + 1))
    }
    local f
    for f in VERSION Resources/Info.plist Resources/AppIcon.icns \
             "$SANDBOX_ENTITLEMENTS" scripts/build_app.sh; do
        [ -e "$f" ] || { env_bad "$f"; problems=$((problems + 1)); }
    done

    [ "$problems" = "0" ] && return 0
    echo ""
    echo "$problems problem(s) — this machine cannot build Sleeppy yet."
    return 1
}

# Only what the DMG needs. Checked when you ask for one, not before every build.
#
# The entitlements file is in here because codesign reports a missing one as
# "cannot read entitlement data" partway through a signing run, after the
# universal build has already been paid for.
check_signing_dmg() {
    local problems=0
    security find-identity -v -p codesigning 2>/dev/null \
        | grep -q "Developer ID Application" || {
        env_bad "Developer ID Application certificate" \
                "https://developer.apple.com/account/resources/certificates"
        problems=$((problems + 1))
    }
    [ -f "Resources/${APP_NAME}.entitlements" ] || {
        env_bad "Resources/${APP_NAME}.entitlements" \
                "The hardened runtime's entitlements — deploy_macos.sh signs with it."
        problems=$((problems + 1))
    }
    [ "$problems" = "0" ]
}

# Only what the store package needs: two certificates and a profile that grants
# this exact bundle. Each of these otherwise fails late and unhelpfully — the
# profile one at upload, which is the most expensive place to learn it.
check_signing_asc() {
    local problems=0 app_identity team_id=""

    app_identity="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep "Apple Distribution" | head -n 1 | awk -F '"' '{print $2}')"
    if [ -n "$app_identity" ]; then
        team_id="$(echo "$app_identity" | sed -nE 's/.*\(([A-Z0-9]{10})\)$/\1/p')"
    else
        env_bad "Apple Distribution certificate" \
                "https://developer.apple.com/account/resources/certificates"
        problems=$((problems + 1))
    fi

    security find-identity -v 2>/dev/null \
        | grep -q "3rd Party Mac Developer Installer" || {
        env_bad "3rd Party Mac Developer Installer certificate" \
                "Same page — it signs the .pkg, and is a separate certificate."
        problems=$((problems + 1))
    }

    if [ ! -f "$STORE_PROFILE" ]; then
        env_bad "provisioning profile at $STORE_PROFILE" \
                "Mac App Store profile for $BUNDLE_ID — see BUILD.md."
        problems=$((problems + 1))
    else
        local plist grants
        plist="$(security cms -D -i "$STORE_PROFILE" 2>/dev/null)"
        grants="$(printf '%s' "$plist" \
            | plutil -extract Entitlements.application-identifier raw - 2>/dev/null)"
        [ -z "$grants" ] && grants="$(printf '%s' "$plist" \
            | plutil -extract 'Entitlements.com\.apple\.application-identifier' raw - 2>/dev/null)"

        if [ -n "$team_id" ] && [ "$grants" != "$team_id.$BUNDLE_ID" ]; then
            env_bad "profile grants '${grants:-<unreadable>}'" \
                    "needed $team_id.$BUNDLE_ID"
            problems=$((problems + 1))
        fi
        # A development profile signs cleanly and is then refused at upload,
        # which is the most expensive way to find out you clicked the wrong row.
        if printf '%s' "$plist" | grep -q "get-task-allow"; then
            env_bad "that profile is a DEVELOPMENT profile" \
                    "Apple refuses it at upload. Download the distribution one."
            problems=$((problems + 1))
        fi
    fi

    [ "$problems" = "0" ] && return 0
    echo ""
    echo "$problems problem(s) — see BUILD.md."
    return 1
}

# ----------------------------------------------------------------- outputs ---
#
# Shippable artifacts land here, not in build/. Two reasons: `build/` is
# scratch that the clean task wipes, and a signed DMG or an uploaded package is
# the one thing in this repo you would be annoyed to rebuild. Keeping them apart
# means clean can stay blunt.
#
# The name carries the version, the platform and the architecture, because a
# folder of files called Sleeppy.dmg tells you nothing three releases later —
# and because the version in the name is the one thing a bug report can quote.
OUTPUT_DIR="outputs"

finalize_artifact() {
    local source_file="$1" ext="$2" arch="${3:-universal}" suffix="${4:-}"
    local version
    version="$(cat VERSION 2>/dev/null || echo 0.0.0)"
    # The suffix exists so the two DMGs can sit in the same folder without one
    # silently replacing the other. They are the same version of the same app
    # and differ only in what was compiled into them, which is exactly the
    # difference a filename has to carry.
    local final_name="${APP_NAME}_${version}_macos_${arch}${suffix}.${ext}"

    if [ ! -f "$source_file" ]; then
        echo "Error: expected an artifact at $source_file, found none." >&2
        return 1
    fi
    mkdir -p "$OUTPUT_DIR"
    mv "$source_file" "$OUTPUT_DIR/$final_name" || return 1
    echo "==> $OUTPUT_DIR/$final_name  ($(du -h "$OUTPUT_DIR/$final_name" | awk '{print $1}'))"
}

# ------------------------------------------------------------------ timing ---

format_duration() {
    local minutes=$(( $1 / 60 )) seconds=$(( $1 % 60 ))
    printf "%dm %02ds" "$minutes" "$seconds"
}

run_timed_task() {
    local start_time=$SECONDS
    process_input "$@"
    local status=$?
    printf "Task time: "
    format_duration "$((SECONDS - start_time))"
    printf "\n"
    return "$status"
}

# ------------------------------------------------------------------- build ---

build_app() {
    local label="$1"
    echo "--- BUILDING ${label} ---"
    # Architectures are not echoed here: build_app.sh prints them from `lipo`
    # against the binary it actually produced, which is the truthful version.
    [ -n "${ENTITLEMENTS:-}" ] && echo "    entitlements:  $ENTITLEMENTS"
    ./scripts/build_app.sh || return 1
}

launch_app() {
    warn_if_store_build && return 1
    stop_running_app
    echo "Launching…"
    open "$APP_BUNDLE"
}

# What a bundle actually got signed with, which is the only thing that settles
# whether a "sandboxed build" really is one.
show_entitlements() {
    local dump
    dump="$(codesign -d --entitlements - "$APP_BUNDLE" 2>&1)"
    echo "$dump" | grep -q "app-sandbox" && echo "  sandboxed: YES" || echo "  sandboxed: no"
    echo "$dump" | grep -oE "com\.apple\.security\.[a-z.-]+" | sort -u | sed 's/^/    /'
}

# ----------------------------------------------------------------- install ---

# What actually landed, read back off the bundle rather than assumed from the
# filename the image happened to have.
installed_version_of() {
    local plist="$1/Contents/Info.plist" version build
    version="$(plutil -extract CFBundleShortVersionString raw "$plist" 2>/dev/null)"
    build="$(plutil -extract CFBundleVersion raw "$plist" 2>/dev/null)"
    echo "${APP_NAME} ${version:-?} (build ${build:-?})"
}

# Put the DMG from task 6 into /Applications.
#
# Installing from the disk image rather than copying `build/Sleeppy.app` is the
# whole point: that is the artifact, signature and layout and all, so what ends
# up in /Applications is what a user would have got rather than something
# assembled a different way. It is also the only route that survives a reboot —
# task 1 launches out of `build/`, which the clean task wipes and a Login Item
# then cannot find.
install_from_dmg() {
    local version dmg mountpoint staged installed="/Applications/${APP_NAME}.app"

    version="${VERSION:-$(cat VERSION 2>/dev/null || echo 0.0.0)}"
    dmg="$OUTPUT_DIR/${APP_NAME}_${version}_macos_universal_store.dmg"

    if [ ! -f "$dmg" ]; then
        echo "No store DMG for version $version at:"
        echo "    $dmg"
        echo ""
        echo "Build one first:  ./run_task.sh 6"
        return 1
    fi

    echo "--- INSTALLING ---"
    echo "    from:  $dmg"
    echo "    to:    $installed"

    # A private mountpoint rather than /Volumes/Sleeppy: an image of this name
    # may already be mounted, and macOS silently mounts the second one as
    # "Sleeppy 1", which is how you install yesterday's build while reading
    # today's filename off the screen.
    mountpoint="$(mktemp -d "${TMPDIR:-/tmp}/sleeppy-install.XXXXXX")" || return 1
    if ! hdiutil attach "$dmg" -mountpoint "$mountpoint" \
            -nobrowse -readonly -quiet; then
        echo "Could not mount $dmg" >&2
        rmdir "$mountpoint" 2>/dev/null
        return 1
    fi

    # From here on every exit unmounts. A left-behind mount is not destructive,
    # but it is confusing later and it pins the file.
    local status=0
    staged="$mountpoint/${APP_NAME}.app"

    if [ ! -d "$staged" ]; then
        echo "No ${APP_NAME}.app inside that image." >&2
        status=1
    # `codesign --verify` and deliberately not `spctl --assess`: these DMGs are
    # signed and *not* notarized, by design — task 6 says so — so Gatekeeper's
    # assessment fails on principle and would reject a perfectly good build.
    # What matters here is that the bundle is intact and unmodified.
    elif ! codesign --verify --strict "$staged" 2>/dev/null; then
        echo "The app in that image fails signature verification — not installing." >&2
        status=1
    fi

    if [ "$status" = "0" ]; then
        stop_running_app

        # Replaced outright rather than copied over. A bundle is a directory,
        # and copying onto one leaves any file the new build dropped still
        # sitting there — which at best is dead weight and at worst breaks the
        # signature, since the seal covers the whole bundle and a stray file is
        # a modification.
        if [ -d "$installed" ]; then
            echo "Replacing the copy already in /Applications…"
            rm -rf "$installed" || status=1
        fi
        # ditto, not cp: it carries extended attributes and symlinks across
        # intact, and a code signature is stored in exactly those.
        [ "$status" = "0" ] && { ditto "$staged" "$installed" || status=1; }
    fi

    hdiutil detach "$mountpoint" -quiet 2>/dev/null \
        || hdiutil detach "$mountpoint" -force -quiet 2>/dev/null
    rmdir "$mountpoint" 2>/dev/null

    [ "$status" = "0" ] || return 1

    echo "==> Installed $(installed_version_of "$installed")"
    echo "Launching…"
    open "$installed"
}

# ----------------------------------------------------------------- release ---
#
# The files a GitHub release carries, built from the tag rather than from this
# checkout. The compiler writes source and object paths into the binary, so a
# build here would carry this machine's folders to everyone who downloads it;
# a worktree under /tmp carries nothing worth reading. Ad-hoc signed and not
# notarized — the release notes tell users how to open it.
#
# Builds only. Publishing is `gh release create`, typed by hand: see BUILD.md.
RELEASE_DIR="$OUTPUT_DIR/release"
RELEASE_NOTES_TEMPLATE=".github/release-notes.md"

# Everything that must be true of the app before it leaves, read off the bundle.
check_release_app() {
    local app="$1" exe="$1/Contents/MacOS/${APP_NAME}" problems=0
    local leaks ids declared arch minos

    leaks="$(grep -rlaF -e "$HOME" -e "$REPO_ROOT" -e "$(pwd -P)" -e "/Volumes/" "$app")"
    if [ -n "$leaks" ]; then
        env_bad "a path from this machine is in the app" "$(echo "$leaks" | head -n 3)"
        problems=$((problems + 1))
    else
        env_ok "no paths from this machine"
    fi

    # Any name or team on a signing certificate in this keychain, without
    # printing which: the output of this task is not the place to repeat it.
    ids="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -nE 's/.*"[^:]+: (.*) \(([A-Z0-9]{10})\)"$/\1\
\2/p' | sort -u)"
    if [ -n "$ids" ] && grep -rlaqF -f <(echo "$ids") "$app"; then
        env_bad "a certificate name or team ID from this keychain is in the app"
        problems=$((problems + 1))
    else
        env_ok "no certificate names or team IDs"
    fi

    if codesign -dv "$app" 2>&1 | grep -q '^Signature=adhoc$' \
            && codesign --verify --deep --strict "$app" 2>/dev/null; then
        env_ok "ad-hoc signature, valid"
    else
        env_bad "signature is not a valid ad-hoc one" "codesign -dv $app"
        problems=$((problems + 1))
    fi

    # The declared minimum has to cover the most demanding slice, or the app
    # installs on a Mac it then cannot start on.
    declared="$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")"
    for arch in arm64 x86_64; do
        minos="$(otool -arch "$arch" -l "$exe" 2>/dev/null | awk '/minos/{print $2; exit}')"
        if [ -z "$minos" ]; then
            env_bad "no $arch slice" "the release is universal"
            problems=$((problems + 1))
        elif [ "$(printf '%s\n%s\n' "$declared" "$minos" | sort -V | tail -n 1)" != "$declared" ]; then
            env_bad "$arch needs macOS $minos, Info.plist says $declared"
            problems=$((problems + 1))
        else
            env_ok "$arch runs on macOS $minos (declared $declared)"
        fi
    done

    [ "$problems" = "0" ]
}

build_release() {
    local version tag ref out work app dmg staging status=0

    version="${VERSION:-$(cat VERSION 2>/dev/null || echo 0.0.0)}"
    tag="v$version"
    ref="${REF:-$tag}"
    out="$RELEASE_DIR/$tag"

    if ! git rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
        echo "No $ref to build from."
        echo ""
        echo "Tag the release first:  git tag -a $tag -m \"Sleeppy $version\""
        echo "Or rehearse on HEAD:    REF=HEAD ./run_task.sh release"
        return 1
    fi
    if [ "$(git show "$ref:VERSION" 2>/dev/null)" != "$version" ]; then
        echo "VERSION at $ref is '$(git show "$ref:VERSION" 2>/dev/null)', not $version."
        return 1
    fi
    if [ "$ref" != "$tag" ]; then
        # Kept apart so a rehearsal can never be mistaken for the real files.
        out="$RELEASE_DIR/rehearsal"
        echo "REHEARSAL: building $ref, which is not $tag. Not for publishing."
        echo "Uncommitted changes are not in it."
    fi

    echo "--- RELEASE FILES FOR $tag ---"
    work="$(mktemp -d /tmp/sleeppy-release.XXXXXX)" || return 1
    git worktree add --detach --quiet "$work" "$ref" || { rmdir "$work"; return 1; }

    # Emptied rather than inherited: a stray export must not ship a stripped or
    # sandboxed app under the public name.
    ( cd "$work" && STORE= ENTITLEMENTS= VERSION="$version" ARCHS="arm64 x86_64" \
        ./scripts/build_app.sh ) || status=1
    app="$work/build/${APP_NAME}.app"

    if [ "$status" = "0" ]; then
        echo "--- CHECKING ---"
        check_release_app "$app" || status=1
    fi

    if [ "$status" = "0" ]; then
        dmg="${APP_NAME}_${version}_macos_universal.dmg"
        rm -rf "$out" && mkdir -p "$out" || status=1
        staging="$work/dmg"
        mkdir -p "$staging"
        ditto "$app" "$staging/${APP_NAME}.app"
        ln -s /Applications "$staging/Applications"
        hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$staging" \
            -format UDZO -ov "$out/$dmg" || status=1
    fi

    if [ "$status" = "0" ]; then
        ( cd "$out" && shasum -a 256 "$dmg" > SHA256SUMS.txt )
        if [ -f "$work/$RELEASE_NOTES_TEMPLATE" ]; then
            sed -e "s/{{VERSION}}/$version/g" -e "s/{{TAG}}/$tag/g" \
                "$work/$RELEASE_NOTES_TEMPLATE" > "$out/release-notes.md"
        else
            echo "No $RELEASE_NOTES_TEMPLATE at $ref." >&2
            status=1
        fi
    fi

    git worktree remove --force "$work"
    [ "$status" = "0" ] || { echo "Release files NOT built."; return 1; }

    echo "==> $out/"
    ls -1 "$out" | sed 's/^/    /'
    [ "$ref" != "$tag" ] && return 0
    echo ""
    echo "Publish by hand, as a draft first (BUILD.md, Releasing):"
    echo "    gh release create $tag $out/$dmg $out/SHA256SUMS.txt \\"
    echo "        --title \"Sleeppy $version\" --notes-file $out/release-notes.md \\"
    echo "        --generate-notes --draft"
}

# ---------------------------------------------------------------- dispatch ---

process_input() {
    case "$(echo "$1" | tr '[:upper:]' '[:lower:]')" in
        # Host arch, because this build only ever runs on this Mac. SANDBOX=1
        # builds it under the store's entitlements and still runs — the one
        # build that is both sandboxed and runnable, and the only way to see
        # sandboxed behaviour before Apple does.
        1|"run"|"build")
            check_base || return 1
            if [ -n "${SANDBOX:-}" ]; then
                [ -f "$SANDBOX_ENTITLEMENTS" ] || {
                    echo "Missing $SANDBOX_ENTITLEMENTS"; return 1; }
                ENTITLEMENTS="$SANDBOX_ENTITLEMENTS" ARCHS="${ARCHS:-$(uname -m)}" \
                    build_app "SANDBOXED (App Store conditions)" || return 1
                echo ""
                show_entitlements
            else
                ARCHS="${ARCHS:-$(uname -m)}" build_app "THIS MAC" || return 1
            fi
            launch_app
            ;;

        # Signed, not notarized. Notarization goes out to Apple and waits, which
        # is a release step, and this runner is for developing. `make dmg`
        # notarizes and staples — see BUILD.md.
        2|"dmg")
            check_base || return 1
            check_signing_dmg || return 1
            echo "--- SIGNED DMG (not notarized) ---"
            echo "For machines you own. Any other Mac refuses a download of it."
            echo "All three sleep routes: IOKit, then pmset, then Apple events."
            # STORE is emptied rather than merely left alone. This is the build
            # that goes to other people, and if it is ever exported in a shell
            # — task 6 is one command away — it must not quietly ship a
            # stripped app under the public name.
            STORE= ALLOW_UNNOTARIZED=1 ./scripts/deploy_macos.sh || return 1
            finalize_artifact "build/${APP_NAME}.dmg" dmg || return 1
            ;;

        # The store shape, in something that runs. The .pkg from task 3 cannot
        # be launched on this Mac at all — Apple Distribution signatures are
        # only valid through the store — so without this there is no way to use
        # the app as the store will ship it before Apple has shipped it.
        # Signed, not notarized, like task 2 — this runner builds, it does not
        # release. Carried to another Mac the DMG needs one right-click ▸ Open
        # over there; `STORE=1 make dmg` is the notarized form of the same
        # shape if that ever stops being worth the click.
        6|"dmg-store"|"mine")
            check_base || return 1
            check_signing_dmg || return 1
            echo "--- SIGNED DMG, STORE SHAPE (not notarized) ---"
            echo "One sleep route: IOKit only. pmset and the Apple event route"
            echo "are not in this binary. Same code the .pkg is built from, in"
            echo "a signature a Mac will actually run."
            STORE=1 ALLOW_UNNOTARIZED=1 ./scripts/deploy_macos.sh || return 1
            finalize_artifact "build/${APP_NAME}.dmg" dmg universal _store || return 1
            ;;

        # The other half of task 6. Building the image and never installing it
        # leaves the app you actually use behind whatever you last dragged in
        # by hand, which is how a fix sits in outputs/ for a week while the
        # menu bar runs the build that has the bug.
        7|"install")
            check_base || return 1
            install_from_dmg || return 1
            ;;

        # What a GitHub release carries, from the tag, in /tmp. REF=HEAD
        # rehearses it. Uploading is not a task; BUILD.md has the command.
        8|"release")
            check_base || return 1
            build_release || return 1
            ;;

        3|"asc"|"mas"|"store"|"pkg")
            check_base || return 1
            check_signing_asc || return 1
            echo "--- APP STORE PACKAGE ---"
            ./scripts/build_mas.sh || return 1
            finalize_artifact "build/${APP_NAME}.pkg" pkg || return 1
            echo ""
            echo "Upload it — see BUILD.md. build/${APP_NAME}.app is now the"
            echo "store build and will not run here; task 1 rebuilds a runnable"
            echo "one without touching the package."
            ;;

        4|"test")
            check_base || return 1
            echo "--- RUNNING TEST SUITE ---"
            swift test || { echo "Tests failed."; return 1; }
            ;;

        # Deliberately does not touch outputs/. Clean is for scratch you can
        # regenerate in seconds; a signed artifact is not that, and wiping one
        # by reflex is the kind of thing you only notice afterwards.
        5|"clean")
            echo "--- CLEANING ---"
            rm -rf .build build
            echo "Removed .build and build. $OUTPUT_DIR/ left alone."
            ;;

        q|"quit"|"exit")
            echo "Exiting..."
            SHOULD_QUIT=1
            ;;

        *)
            echo "Invalid selection: $1"
            return 1
            ;;
    esac
    return 0
}

# ------------------------------------------------------------------- entry ---

if [ "$#" -gt 0 ]; then
    run_timed_task "$@"
    exit $?
fi

# Once, before the menu is ever shown: if this machine cannot build, saying so
# now beats letting someone pick a task and read a compiler error.
check_base || exit 1

while true; do
    echo ""
    echo "=================================================="
    echo "          Sleeppy Build & Task Runner              "
    echo "=================================================="
    echo "  1)  Build & Run          (this Mac)"
    echo "  2)  DMG                  (signed, to hand out — all three routes)"
    echo "  3)  App Store package    (upload ready)"
    echo "  4)  Test"
    echo "  5)  Clean"
    echo "  6)  DMG, store shape     (signed, for you — task 2 built like task 3)"
    echo "  7)  Install              (task 6's DMG into /Applications, and run it)"
    echo "  8)  Release files        (ad-hoc DMG from the tag — you publish it)"
    echo "  q)  Quit"
    echo ""
    read -p "Select a task (1-8 or q): " input

    # A failed task leaves the menu up — you almost always want another go at
    # it. Only the quit task ends the loop.
    run_timed_task "$input"
    [ "$SHOULD_QUIT" = "1" ] && break
done
