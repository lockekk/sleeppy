# Building Sleepy

Everything behind the product. [README.md](README.md) is what the app does;
this is how it's built, tested, driven from a script, and shipped.

Requires Xcode 15+; the result runs on macOS 13+.

## Build and run

```bash
git clone https://github.com/lockekk/sleepy.git
cd sleepy
make app        # → build/Sleepy.app
open build/Sleepy.app
```

The full set of targets:

```bash
make test     # run the test suite
make app      # build build/Sleepy.app (universal, ad-hoc signed)
make run      # build and launch
make icon     # regenerate Resources/AppIcon.icns from scripts/make_icon.swift
make dmg      # signed + notarized DMG (see Releasing)
make clean
```

The project is a plain SwiftPM package — no `.xcodeproj`, no dependencies.
`swift build` and `swift test` work directly.

`./run_task.sh` wraps all of this in a menu — builds with options, the sandboxed
build, switching the sleep route, and the wake-reason probe. Run it bare for the
menu, or name a task: `./run_task.sh sandbox`, `./run_task.sh 2f`.
`./run_task.sh cli` prints what the readers currently see, and sleeps nothing.
Named tasks exit with that task's own status, so they chain with `&&` and can be
called from CI.

## Layout

| Path | What's in it |
|---|---|
| `Sources/SleepyCore/` | The state machine and its system interfaces. No AppKit UI, fully tested. |
| `Sources/Sleepy/` | The AppKit shell: status item, preferences window, login item. |
| `Tests/SleepyCoreTests/` | 161 tests covering the sleep sequence, pause and resume, the driver, the wake watch, sleep routing, history, preference clamping, and command-line parsing. |
| `scripts/` | Bundle assembly, signing/notarization, icon generation. |

The split exists so the interesting part can be tested without a running
`NSApplication`. `SleepCoordinator` takes time and mouse-idle age as *arguments*
rather than reading them, so a complete arm → countdown → settle → sleep
sequence runs in the test suite in microseconds and never touches the real
machine. Anything with a decision worth testing belongs in `SleepyCore` behind a
protocol — `WakeReasonReading`, `InputActivityMonitoring`, `RemoteSessionDetecting`
and `SystemSleeping` all exist for that reason, and each has a fake in the tests
rather than a live system call.

## The command line

The same binary inside the bundle answers to a few commands, so a script can ask
what Sleepy sees without a click and without a screenshot:

```bash
S=/Applications/Sleepy.app/Contents/MacOS/Sleepy

$S probe                 # what the wake, mouse and remote-login readers see
$S probe --json          # the same, for something that isn't a person
$S status                # is it running, and how is it configured
$S sleep                 # what clicking Sleep Now does
$S sleep --dry-run       # run both stages, then report instead of sleeping
$S cancel                # what Cancel Sleep does
$S help                  # options, ranges and exit codes
```

`sleep` takes `--countdown`, `--quiet`, `--method` and `--timeout`; unflagged, it
inherits your preferences, so a bare `sleep` and a click are the same thing.

Two behaviours are worth knowing:

- **A remote login is a refusal, not a prompt.** There is no dialog to show, and
  the one the menu bar shows defaults to Cancel — so `sleep` exits 3 and does
  nothing while somebody is logged in from elsewhere. `--yes` overrides it.
- **`--dry-run` sleeps nothing.** It runs the real countdown and the real
  stillness check against the real mouse, then reports what would have happened.
  It needs no running app, which makes it the part that is safe to automate.

A real `sleep` is handed to the running app rather than performed in the CLI
process: one countdown instead of two racing, the menu bar shows it coming, and
the sleep happens inside the signed bundle where the sandbox grant applies. It
therefore needs Sleepy to be running, and exit 0 means the app took the request,
not that the Mac is already asleep.

The parsing side follows the same split as the app: `CommandLineOptions.swift`
and `CommandLineReports.swift` are pure — argv in, values out, no IO — and
`Sources/Sleepy/CommandLineRunner.swift` is the part that reads the machine and
prints.

## Verifying a change

**Don't verify by actually sleeping the Mac**, and don't synthesize clicks or key
events to drive the GUI. Somebody may be on this machine, possibly over SSH, in
which case a sleep disconnects them mid-command — the exact failure this app goes
out of its way to prevent.

What to do instead:

- Test the decision on a fake clock. A real sleeper is never constructed in the
  tests; `SleepDriverTests` injects one that records instead of sleeping.
- To check a reader against live machine state, use `probe` and `status`, which
  only read, or `sleep --dry-run`, which runs both stages against the real clock
  and the real mouse and swaps out only the last step:

  ```bash
  build/Sleepy.app/Contents/MacOS/Sleepy probe --json
  build/Sleepy.app/Contents/MacOS/Sleepy sleep --dry-run --countdown 2 --quiet 1
  ```

- **`Sleepy sleep` without `--dry-run` really sleeps the Mac.** It refuses while
  somebody is logged in remotely, but don't lean on that — check `probe` first
  and leave the live path to a human.

[docs/VERIFYING.md](docs/VERIFYING.md) is the checklist for the behaviour that
genuinely needs a Mac and a human: the sleep sequence, the wake watch, and the
three sleep routes. Add to that document rather than improvising a check.

Read-only inspection is always fine: `pmset -g`, `pmset -g assertions`, `who`,
`ioreg`, `codesign -d`. Note that `pmset -g` is harmless and `pmset sleepnow` is
not.

## The sleep routes

`IOPMSleepSystem` is the one that ships. There are two more, kept as fallbacks
and not expected to run: `/usr/bin/pmset sleepnow` as a subprocess, and an Apple
event asking System Events to do it. The last one costs a consent prompt on
first use and an entry in Privacy & Security ▸ Automation that can be revoked
later, which is why it is last.

The default, `auto`, tries them in that order and stops at the first that works
— so a normal build never spawns anything and never asks for anything. Any route
can be forced, for testing which is which:

```bash
defaults write com.sleepy.app sleepMethod iokit        # IOPMSleepSystem only
defaults write com.sleepy.app sleepMethod pmset        # pmset only
defaults write com.sleepy.app sleepMethod applescript  # Apple events only
defaults write com.sleepy.app sleepMethod auto         # the default
```

It's read at launch, so quit and reopen Sleepy after changing it.

## The App Store build

Sleepy runs sandboxed with no exceptions at all — `IOPMSleepSystem` is reachable
from inside the App Sandbox, which grants every app the `RootDomainUserClient`
it needs. So the store build's entitlements file is a single key, there is no
consent prompt, and nothing about how the app works has to change.
[docs/APP_STORE.md](docs/APP_STORE.md) is the evidence, including what was
measured on both sides of the sandbox and the one thing that doesn't survive it
(the `utmpx` login database, which costs the remote-login alert its hostnames).

Build one to see for yourself:

```bash
ENTITLEMENTS=Resources/SleepyMAS.entitlements make app
```

A sandboxed build gets its own container: its preferences start empty, its sleep
history is separate, and `defaults write com.sleepy.app …` won't reach it.

To find out whether some other system reading survives the sandbox, sign a
throwaway bundle with `Resources/SleepyMAS.entitlements` and have it *read* and
print. Never have a probe call `IOPMSleepSystem` or run `pmset sleepnow`.

## Releasing

Needs an Apple Developer Program membership: a **Developer ID Application**
certificate in the keychain, and a notarytool keychain profile created once
with

```bash
xcrun notarytool store-credentials "sleepy-notary" \
    --apple-id <your-apple-id> --team-id <your-team-id>
```

(the password it asks for is an [app-specific
password](https://account.apple.com), not your Apple ID password). Then:

```bash
# bump VERSION first
make dmg     # → build/Sleepy.dmg, signed, notarized and stapled
```

The script fails loudly rather than shipping a half-signed artifact: a
notarization that comes back `Invalid` is an error even though `notarytool`
exits 0 for it, and the closing success line only prints when notarization
actually happened. `ALLOW_UNNOTARIZED=1` skips notarization for local testing —
the result trips Gatekeeper on every Mac but the one that built it, so never
distribute one.

Verify a build with:

```bash
spctl -a -vv build/Sleepy.app
# want: accepted, source=Notarized Developer ID
```

## Known gaps

- Screen sharing is invisible to both the remote-login check and the input
  monitor, so a screen-sharing session can still be slept on.
- No sleep has been observed on real hardware by any route, including the one
  that ships. What is proven is that its connection opens on both sides of the
  sandbox.
- `utmpx` reads as empty inside the sandbox, so a Mac App Store build detects
  remote logins through the power assertion alone and cannot name the host.
- The wake-reason and remote-login strings macOS exposes are undocumented and
  vary by hardware and OS version. They are matched loosely on purpose, and
  anything unrecognised errs toward *not* sleeping.
