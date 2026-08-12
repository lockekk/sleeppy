#!/bin/bash
#
# Sleepy Build & Task Runner
#
#     ./run_task.sh              # interactive menu
#     ./run_task.sh test         # or by number: ./run_task.sh 1
#     ./run_task.sh sandbox      # the store build — see docs/APP_STORE.md
#
# Build options, as environment variables:
#
#     ARCHS="arm64"                                  host-only build, much faster
#     ENTITLEMENTS=Resources/SleepyMAS.entitlements  sign with these entitlements
#     VERSION=1.1.0                                  override the VERSION file
#
# Most tasks need macOS. `clean` and `verify` work anywhere, so the repo stays
# usable from a Linux checkout.
#
# Given a task name, the exit status is that task's own: 0 if it worked,
# non-zero if it didn't. So `./run_task.sh test && ./run_task.sh build` does
# what it looks like it does, and CI can call this directly.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO_ROOT" || exit 1

# Set by the quit task. The menu loop reads this to decide whether to stop,
# which leaves the exit status free to mean what it normally means: whether the
# task succeeded. Overloading the status for both is how `./run_task.sh test`
# used to report a pass on a red suite.
SHOULD_QUIT=0

APP_NAME="Sleepy"
BUNDLE_ID="com.sleepy.app"
APP_BUNDLE="build/${APP_NAME}.app"
SANDBOX_ENTITLEMENTS="Resources/SleepyMAS.entitlements"
# `defaults` takes a domain or a path without the .plist suffix. A sandboxed
# build reads this one instead of the normal domain, which is the single most
# confusing thing about testing one.
CONTAINER_DOMAIN="$HOME/Library/Containers/${BUNDLE_ID}/Data/Library/Preferences/${BUNDLE_ID}"

# ------------------------------------------------------------------ guards ---

require_macos() {
    if [ "$(uname -s)" != "Darwin" ]; then
        echo "This task needs macOS — Sleepy is an AppKit app and the package"
        echo "declares .macOS(.v13), so it cannot even compile elsewhere."
        return 1
    fi
    if ! command -v swift >/dev/null 2>&1; then
        echo "swift not found. Install Xcode (15+) or the command line tools."
        return 1
    fi
    return 0
}

# Two copies means two moons in the menu bar and two countdowns racing each
# other, which reads as the app being broken. Always clear the way first.
stop_running_app() {
    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        # Braced because the ellipsis follows immediately: bash takes the
        # first byte of a multibyte character to be part of the variable
        # name, so `$APP_NAME…` expands an unset name and prints the rest of
        # the character as loose bytes.
        echo "Quitting the running ${APP_NAME}…"
        pkill -x "$APP_NAME"
        # cfprefsd writes a quitting app's defaults back out; give it a moment
        # so a preference set right after this is not overwritten.
        sleep 1
    fi
}

# ------------------------------------------------------------------ timing ---

format_duration() {
    local elapsed="$1"
    local minutes=$((elapsed / 60))
    local seconds=$((elapsed % 60))
    printf "%dm %02ds" "$minutes" "$seconds"
}

is_timed_input() {
    case "$(echo "$1" | tr '[:upper:]' '[:lower:]')" in
        1|"test"|\
        2|"run"|2f|"run-fast"|\
        3|"build"|3f|"build-fast"|\
        4|"sandbox"|\
        8|"dmg")
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

run_timed_task() {
    local input="$1"
    if ! is_timed_input "$input"; then
        process_input "$@"
        return $?
    fi

    local start_time=$SECONDS
    process_input "$@"
    local status=$?
    local elapsed=$((SECONDS - start_time))

    printf "Task time: "
    format_duration "$elapsed"
    printf "\n"
    return "$status"
}

# ------------------------------------------------------------------- build ---

build_app() {
    local label="$1"
    echo "--- BUILDING ${label} ---"
    [ -n "${ARCHS:-}" ] && echo "    architectures: $ARCHS"
    [ -n "${ENTITLEMENTS:-}" ] && echo "    entitlements:  $ENTITLEMENTS"
    ./scripts/build_app.sh || return 1
}

launch_app() {
    stop_running_app
    echo "Launching — look for the moon in the menu bar, there is no Dock icon."
    open "$APP_BUNDLE"
}

# What a bundle actually got signed with, which is the only thing that settles
# whether a "sandboxed build" really is one.
show_entitlements() {
    if [ ! -d "$APP_BUNDLE" ]; then
        echo "  (no bundle at $APP_BUNDLE)"
        return
    fi
    local dump
    dump="$(codesign -d --entitlements - "$APP_BUNDLE" 2>&1)"
    if echo "$dump" | grep -q "app-sandbox"; then
        echo "  sandboxed: YES"
    else
        echo "  sandboxed: no"
    fi
    echo "$dump" | grep -oE "com\.apple\.security\.[a-z.-]+" | sort -u | sed 's/^/    /'
}

read_default() {
    local domain="$1" key="$2"
    defaults read "$domain" "$key" 2>/dev/null || echo "(unset)"
}

# --------------------------------------------------------------- sub-tasks ---

choose_sleep_method() {
    echo "Which route should Sleepy use to sleep the Mac?"
    echo "  1) auto        IOKit, then pmset, then Apple events (the default)"
    echo "  2) iokit       IOPMSleepSystem only — what ships, sandboxed or not"
    echo "  3) pmset       pmset only — the subprocess route on its own"
    echo "  4) applescript Apple events only — consent prompt, even outside the sandbox"
    local choice method
    read -p "Select (1-4, or Enter to cancel): " choice
    case "$choice" in
        1) method="auto" ;;
        2) method="iokit" ;;
        3) method="pmset" ;;
        4) method="applescript" ;;
        *) echo "Cancelled."; return 0 ;;
    esac

    # Read at launch, and cfprefsd would otherwise flush the old value back over
    # this one when the app quits.
    stop_running_app

    defaults write "$BUNDLE_ID" sleepMethod "$method"
    echo "Set sleepMethod = $method  (normal build)"

    if [ -f "${CONTAINER_DOMAIN}.plist" ]; then
        defaults write "$CONTAINER_DOMAIN" sleepMethod "$method"
        echo "Set sleepMethod = $method  (sandboxed build's container)"
    fi

    local relaunch
    read -p "Relaunch $APP_NAME now? [y/N] " relaunch
    case "$relaunch" in
        y|Y) [ -d "$APP_BUNDLE" ] && open "$APP_BUNDLE" || echo "No bundle yet — build first." ;;
    esac
}

# The wake reason is two undocumented strings that differ between Macs. This is
# the evidence for whether the classifier in WakeReason.swift matches yours.
probe_wake_reason() {
    echo "--- WAKE REASON (run this right after a wake) ---"
    echo ""
    echo "IOPMrootDomain — what the app itself reads:"
    ioreg -n IOPMrootDomain -r -d 1 | grep -iE "wake" | sed 's/^ */  /'
    echo ""
    echo "Power log — the same thing, with timestamps:"
    pmset -g log | grep -iE "wake from|due to" | tail -20 | sed 's/^/  /'
    echo ""
    echo "A HID wake should show 'Wake Type' of HID Activity; a lid or power"
    echo "button wake should name it in 'Wake Reason'. If they don't, the"
    echo "matcher in Sources/SleepyCore/WakeReason.swift needs your wording."
}

# Task 6 greps ioreg and pmset for the raw strings. This asks the app itself
# what it made of them, which is the part that can actually be wrong — and it
# asks the same question about the mouse and about remote logins. Read-only:
# nothing here can sleep the Mac.
run_cli_probe() {
    echo "--- WHAT SLEEPY'S READERS SEE ---"
    if [ ! -d "$APP_BUNDLE" ]; then
        echo "No bundle at $APP_BUNDLE. Build it first (task 3)."
        return 1
    fi

    local binary="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
    "$binary" probe || return 1
    echo ""
    "$binary" status || return 1
    echo ""
    echo "Rehearse a sleep without sleeping anything:"
    echo "  $binary sleep --dry-run --countdown 2 --quiet 1"
    echo ""
    echo "That runs both stages on the real clock and the real mouse, then"
    echo "reports instead of sleeping. Exit 0 would have slept, 3 refused for a"
    echo "remote login, 4 ran out of patience. \`$APP_NAME help\` has the rest."
}

show_state() {
    echo "--- STATE ---"
    echo ""
    echo "Repo:"
    echo "  version:  $(cat VERSION 2>/dev/null || echo '(no VERSION file)')"
    echo "  branch:   $(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '(not a git checkout)')"
    echo ""

    if [ "$(uname -s)" != "Darwin" ]; then
        echo "(not macOS — nothing else to report)"
        return 0
    fi

    echo "Bundle ($APP_BUNDLE):"
    if [ -d "$APP_BUNDLE" ]; then
        echo "  built:    $(date -r "$APP_BUNDLE" '+%Y-%m-%d %H:%M')"
        echo "  arches:   $(lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 2>/dev/null)"
        show_entitlements
    else
        echo "  (not built)"
    fi
    echo ""

    # "(unset)" means the app is using its registered default, not that the
    # setting is missing — protectRemoteSessions in particular defaults to on.
    echo "Preferences (normal build):"
    echo "  sleepMethod:           $(read_default "$BUNDLE_ID" sleepMethod)"
    echo "  autoSleepAfterWake:    $(read_default "$BUNDLE_ID" autoSleepAfterWake)"
    echo "  wakeCooldownSeconds:   $(read_default "$BUNDLE_ID" wakeCooldownSeconds)"
    echo "  protectRemoteSessions: $(read_default "$BUNDLE_ID" protectRemoteSessions)"

    if [ -f "${CONTAINER_DOMAIN}.plist" ]; then
        echo ""
        echo "Preferences (sandboxed build's container — separate on purpose):"
        echo "  sleepMethod:           $(read_default "$CONTAINER_DOMAIN" sleepMethod)"
        echo "  autoSleepAfterWake:    $(read_default "$CONTAINER_DOMAIN" autoSleepAfterWake)"
        echo "  protectRemoteSessions: $(read_default "$CONTAINER_DOMAIN" protectRemoteSessions)"
    fi
    echo ""

    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        echo "Running:  yes (pid $(pgrep -x "$APP_NAME" | tr '\n' ' '))"
    else
        echo "Running:  no"
    fi
}

# ---------------------------------------------------------------- dispatch ---

process_input() {
    local input_lower
    input_lower=$(echo "$1" | tr '[:upper:]' '[:lower:]')

    case "$input_lower" in
        1|"test")
            require_macos || return 1
            echo "--- RUNNING TEST SUITE ---"
            swift test || { echo "Tests failed."; return 1; }
            ;;

        2|"run")
            require_macos || return 1
            build_app "UNIVERSAL" || return 1
            launch_app
            ;;

        2f|"run-fast")
            require_macos || return 1
            ARCHS="$(uname -m)" build_app "HOST ARCH ONLY" || return 1
            launch_app
            ;;

        3|"build")
            require_macos || return 1
            build_app "UNIVERSAL" || return 1
            ;;

        3f|"build-fast")
            require_macos || return 1
            ARCHS="$(uname -m)" build_app "HOST ARCH ONLY" || return 1
            ;;

        4|"sandbox")
            require_macos || return 1
            if [ ! -f "$SANDBOX_ENTITLEMENTS" ]; then
                echo "Missing $SANDBOX_ENTITLEMENTS"
                return 1
            fi
            ENTITLEMENTS="$SANDBOX_ENTITLEMENTS" ARCHS="${ARCHS:-$(uname -m)}" \
                build_app "SANDBOXED (App Store conditions)" || return 1
            echo ""
            show_entitlements
            echo ""
            echo "This build reads its preferences from its own container, not"
            echo "from '$BUNDLE_ID'. Its history starts empty; that is expected."
            echo "Set its sleep route with task 5, then click the moon:"
            echo "  iokit       -> the one that matters; expect a sleep, no prompt"
            echo "  auto        -> what a store build would do; a consent prompt"
            echo "                 here means iokit failed and fell through"
            echo "See docs/APP_STORE.md for what has already been measured."
            echo ""
            local launch
            read -p "Launch it now? [y/N] " launch
            case "$launch" in y|Y) launch_app ;; esac
            ;;

        5|"method"|"sleep-method")
            require_macos || return 1
            choose_sleep_method
            ;;

        6|"probe"|"wake")
            require_macos || return 1
            probe_wake_reason
            ;;

        7|"state"|"status")
            show_state
            ;;

        8|"dmg"|"release")
            require_macos || return 1
            echo "--- SIGNED + NOTARIZED DMG ---"
            echo "Needs a Developer ID cert and a notarytool profile; see BUILD.md."
            ./scripts/deploy_macos.sh || return 1
            ;;

        8m|"mas"|"store"|"pkg")
            require_macos || return 1
            echo "--- APP STORE PACKAGE ---"
            echo "Needs an Apple Distribution cert, a 3rd Party Mac Developer"
            echo "Installer cert, and a provisioning profile; see docs/APP_STORE.md."
            ./scripts/build_mas.sh || return 1
            ;;

        9|"icon")
            require_macos || return 1
            echo "--- REGENERATING AppIcon.icns ---"
            swift scripts/make_icon.swift . || return 1
            ;;

        10|"clean")
            echo "--- CLEANING ---"
            rm -rf .build build
            echo "Removed .build and build."
            ;;

        11|"reset-automation"|"tcc")
            require_macos || return 1
            echo "--- RESETTING AUTOMATION CONSENT ---"
            echo "The next Apple event sleep will ask for permission again."
            tccutil reset AppleEvents "$BUNDLE_ID"
            ;;

        12|"verify"|"checklist")
            if [ -f docs/VERIFYING.md ]; then
                "${PAGER:-less}" docs/VERIFYING.md
            else
                echo "docs/VERIFYING.md is missing."
                return 1
            fi
            ;;

        # No "probe" alias here: task 6 already answers to it, and a case
        # matches the first pattern that fits, so this one would never run.
        13|"cli"|"readers")
            require_macos || return 1
            run_cli_probe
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

while true; do
    echo ""
    echo "=================================================="
    echo "          Sleepy Build & Task Runner              "
    echo "=================================================="
    echo "  1)  Test (swift test)"
    echo "  2)  Build & Run (universal)"
    echo "  2f) Build & Run (host arch only, faster)"
    echo "  3)  Build only (universal)"
    echo "  3f) Build only (host arch only, faster)"
    echo "  4)  Sandboxed build (App Store conditions)"
    echo "  5)  Sleep route (auto / iokit / pmset / applescript)"
    echo "  6)  Probe wake reason (run right after a wake)"
    echo "  7)  State (bundle, entitlements, preferences)"
    echo "  8)  DMG (signed + notarized)"
    echo "  8m) App Store package (.pkg, sandboxed)"
    echo "  9)  Regenerate icon"
    echo "  10) Clean"
    echo "  11) Reset Automation consent"
    echo "  12) Verification checklist"
    echo "  13) What Sleepy's readers see (probe + status, read-only)"
    echo "  q)  Quit"
    echo ""
    read -p "Select a task (1-13, 2f/3f/8m, or q): " input

    # A failed task leaves the menu up — you almost always want another go at
    # it. Only the quit task ends the loop.
    run_timed_task "$input"
    if [ "$SHOULD_QUIT" -eq 1 ]; then
        break
    fi
done
