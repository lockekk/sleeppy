# Building Sleeppy

Everything behind the product. [README.md](README.md) is what the app does;
this is how it's built, tested, driven from a script, and shipped.

Requires Xcode 15+; the result runs on macOS 13+.

## Build and run

```bash
git clone https://github.com/lockekk/sleeppy.git
cd sleeppy
make app        # → build/Sleeppy.app
open build/Sleeppy.app
```

The full set of targets:

```bash
make test     # run the test suite
make app      # build build/Sleeppy.app (universal, ad-hoc signed)
make run      # build and launch
make icon     # regenerate Resources/AppIcon.icns from scripts/make_icon.swift
make dmg      # signed + notarized DMG (see Releasing)
make clean
```

The project is a plain SwiftPM package — no `.xcodeproj`, no dependencies.
`swift build` and `swift test` work directly.

`./run_task.sh` is the menu. Six tasks, because there are only six things
worth a line:

```bash
./run_task.sh 1     # build and run it here (this Mac's architecture)
./run_task.sh 2     # DMG — signed, not notarized, for machines you own
./run_task.sh 3     # App Store package, upload ready
./run_task.sh 4     # the test suite
./run_task.sh 5     # clean
./run_task.sh 6     # DMG of the store shape — task 2 built the way task 3 is
```

Names work too — `run`, `dmg`, `asc`, `test`, `clean`, `dmg-store` — and a named
task exits with that task's own status, so they chain with `&&` and CI can call
them.

Tasks 2 and 3 move their artifact into `outputs/`, named with the version:

```
outputs/Sleeppy_1.0.0_macos_universal.dmg
outputs/Sleeppy_1.0.0_macos_universal.pkg
```

`outputs/` is deliberately not under `build/`, so clean can stay blunt without
ever wiping something that took certificates to produce. It's gitignored.

`SANDBOX=1 ./run_task.sh 1` builds under the store's entitlements and still
runs. It is the only build that is both sandboxed and runnable, which makes it
the only way to watch sandboxed behaviour before Apple does — the package from
task 3 cannot be launched at all.

Architectures are not a decision you have to make. Task 1 builds for this Mac,
because that is the only machine it will ever run on; tasks 2 and 3 build
universal, because they go to machines you don't own. `ARCHS` overrides either.

The environment is checked automatically, once per run and scoped to the task:
every task confirms the toolchain and the repo's own files, task 2 additionally
wants a Developer ID certificate, and task 3 wants two certificates and a
provisioning profile that grants this exact bundle. Scoping matters — an
unscoped check makes a plain build wait on certificate lookups that have nothing
to do with it. On a machine that has never built this before, the first task you
run tells you what's missing, rather than failing at compile, then at signing,
then at upload twenty minutes later.

Things that used to be tasks and are now just commands, because each was a
one-liner wearing a menu number:

```bash
swift scripts/make_icon.swift .                  # regenerate the icon
less docs/VERIFYING.md                           # the verification checklist
tccutil reset AppleEvents com.lockekk.sleeppy    # forget Automation consent
build/Sleeppy.app/Contents/MacOS/Sleeppy probe   # what the readers see
```

## Layout

| Path | What's in it |
|---|---|
| `Sources/SleeppyCore/` | The state machine and its system interfaces. No AppKit UI, fully tested. |
| `Sources/Sleeppy/` | The AppKit shell: status item, preferences window, login item. |
| `Tests/SleeppyCoreTests/` | 165 tests covering the sleep sequence, pause and resume, the driver, the wake watch, sleep routing, history, preference clamping, and command-line parsing. |
| `scripts/` | Bundle assembly, signing/notarization, icon generation. |

The split exists so the interesting part can be tested without a running
`NSApplication`. `SleepCoordinator` takes time and mouse-idle age as *arguments*
rather than reading them, so a complete arm → countdown → settle → sleep
sequence runs in the test suite in microseconds and never touches the real
machine. Anything with a decision worth testing belongs in `SleeppyCore` behind a
protocol — `WakeReasonReading`, `InputActivityMonitoring`, `RemoteSessionDetecting`
and `SystemSleeping` all exist for that reason, and each has a fake in the tests
rather than a live system call.

## The command line

The same binary inside the bundle answers to a few commands, so a script can ask
what Sleeppy sees without a click and without a screenshot:

```bash
S=/Applications/Sleeppy.app/Contents/MacOS/Sleeppy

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
therefore needs Sleeppy to be running, and exit 0 means the app took the request,
not that the Mac is already asleep.

The parsing side follows the same split as the app: `CommandLineOptions.swift`
and `CommandLineReports.swift` are pure — argv in, values out, no IO — and
`Sources/Sleeppy/CommandLineRunner.swift` is the part that reads the machine and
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
  build/Sleeppy.app/Contents/MacOS/Sleeppy probe --json
  build/Sleeppy.app/Contents/MacOS/Sleeppy sleep --dry-run --countdown 2 --quiet 1
  ```

- **`Sleeppy sleep` without `--dry-run` really sleeps the Mac.** It refuses while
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
defaults write com.lockekk.sleeppy sleepMethod iokit        # IOPMSleepSystem only
defaults write com.lockekk.sleeppy sleepMethod pmset        # pmset only
defaults write com.lockekk.sleeppy sleepMethod applescript  # Apple events only
defaults write com.lockekk.sleeppy sleepMethod auto         # the default
```

It's read at launch, so quit and reopen Sleeppy after changing it.

## The App Store build

Sleeppy runs sandboxed with no exceptions at all — `IOPMSleepSystem` is reachable
from inside the App Sandbox, which grants every app the `RootDomainUserClient`
it needs. So the store build's entitlements file is a single key, there is no
consent prompt, and nothing about how the app works has to change.
[docs/APP_STORE.md](docs/APP_STORE.md) is the evidence, including what was
measured on both sides of the sandbox and the one thing that doesn't survive it
(the `utmpx` login database, which costs the remote-login alert its hostnames).

Build one to see for yourself:

```bash
ENTITLEMENTS=Resources/SleeppyMAS.entitlements make app
```

A sandboxed build gets its own container: its preferences start empty, its sleep
history is separate, and `defaults write com.lockekk.sleeppy …` won't reach it.

To find out whether some other system reading survives the sandbox, sign a
throwaway bundle with `Resources/SleeppyMAS.entitlements` and have it *read* and
print. Never have a probe call `IOPMSleepSystem` or run `pmset sleepnow`.

### The submission package

`./scripts/build_mas.sh` builds the signed `.pkg` App Store Connect wants, and
needs a Mac App Store provisioning profile that it will not create for you.
Register an App ID for `com.lockekk.sleeppy`, make a profile against it, and keep
the download at `~/.config/sleeppy/Sleeppy_Mac_App_Store.provisionprofile`,
owner-only:

```bash
mkdir -p ~/.config/sleeppy && chmod 700 ~/.config/sleeppy
mv ~/Downloads/Sleeppy_Mac_App_Store.provisionprofile ~/.config/sleeppy/
chmod 600 ~/.config/sleeppy/Sleeppy_Mac_App_Store.provisionprofile
```

`0600` on the file and `0700` on the directory: the profile carries your legal
name, and the default `umask` would leave both world-readable on a shared Mac.

Take the profile type seriously. A Mac App Store *distribution* profile downloads
as `.provisionprofile`; a development one downloads as `.mobileprovision` and
carries `get-task-allow`. The development profile will build a package that signs
cleanly and is then refused at upload — a slow way to learn you picked the wrong
row in the portal.

```bash
PROFILE=~/.config/sleeppy/Sleeppy_Mac_App_Store.provisionprofile ./run_task.sh 3
```

Not in the repository, and not in `~/Downloads` or on an external volume. A
profile embeds the Apple Distribution certificate, whose subject is the member's
legal name — the one thing `scripts/build_mas.sh` reads the team ID off the
certificate to avoid committing. `.gitignore` refuses `*.mobileprovision`,
`*.provisionprofile`, `*.p8`, `*.p12` and `*.cer` so it cannot happen by
accident. A download folder on a removable disk is the other failure: the build
takes a path, and an unmounted volume turns a working build into a confusing one.

The file is not a credential — it carries no private key — so losing it costs
nothing. It expires yearly and regenerates from the portal in a minute.

`SKIP_PROFILE=1` builds a package without one. That checks the pipeline and will
not upload.

### Uploading to App Store Connect

Not a `run_task.sh` task, and not part of the build. The runner is for building,
running and installing during development, and it gets invoked casually — an
upload pushes work outward to Apple and should never fire as a side effect of
something else. It lives here instead, as a command you type on purpose.

It needs an App Store Connect API key: Users and Access ▸ Integrations ▸ App
Store Connect API ▸ **+**, role App Manager. The `.p8` is offered exactly once
and Apple keeps no copy, so save it on the spot:

```bash
mkdir -p ~/.appstoreconnect/private_keys
chmod 700 ~/.appstoreconnect ~/.appstoreconnect/private_keys
mv ~/Downloads/AuthKey_<key-id>.p8 ~/.appstoreconnect/private_keys/
chmod 600 ~/.appstoreconnect/private_keys/AuthKey_<key-id>.p8
```

That directory is one of the few `altool` and `notarytool` search by default, so
the key needs no path on the command line — only its ID. The **Key ID** is the
`<key-id>` in the filename; the **Issuer ID** is the UUID at the top of the
Integrations page, and belongs to the account rather than the key.

```bash
xcrun altool --upload-app -f build/Sleeppy.pkg -t macos \
    --apiKey <key-id> --apiIssuer <issuer-id>
```

Transporter, from the Mac App Store, does the same thing by drag and drop.

Then wait. Processing takes 5–30 minutes before the build appears under the
version in App Store Connect, and a build that uploaded cleanly can still be
rejected during processing — watch for the email rather than assuming.

Unlike the provisioning profile, **the `.p8` is a real credential**: a private
key granting API access to the account, unrecoverable if lost. `.gitignore`
refuses `*.p8`, and it has no business anywhere near the repository or a shared
volume.

## Releasing

Two paths produce a DMG and they are not interchangeable:

| | notarizes | sleep routes | good for |
|---|---|---|---|
| `./run_task.sh 2` | no | all three | machines you own |
| `./run_task.sh 6` | no | IOKit only | you, to run what the store gets |
| `make dmg` | yes, and staples | all three | anyone |

Task 6 exists because the `.pkg` cannot be launched here at all — an Apple
Distribution signature is only valid through the store — so it is the only way
to *use* the stripped build before Apple ships it. It carries the `_store`
suffix in `outputs/` so the two DMGs never overwrite each other.

Like task 2 it is signed but not notarized, because the runner builds rather
than releases. Carried to another Mac that costs one right-click ▸ Open the
first time, Gatekeeper having no notarization ticket to check. `STORE=1 make
dmg` is the same shape through the release path, notarized and stapled the way
`make dmg` always is.

The runner's version skips notarization on purpose. `run_task.sh` is for
building, running and installing while developing, and it gets invoked casually;
notarization is a release step that goes out to Apple and waits, so it belongs to
a command typed deliberately. the automatic environment check therefore does not look for
notary credentials — no task it runs needs them.

Do not hand the runner's DMG to anyone else. It is signed but not notarized, so
a Mac that downloads it shows a dialog saying the app cannot be verified and may
contain malware, and since macOS 15 the right-click ▸ Open shortcut is gone — the
only way through is System Settings ▸ Privacy & Security ▸ Open Anyway. Copied
without a quarantine flag (USB, `scp`) it opens quietly, which is exactly why it
is useful for a second machine of your own and useless for distribution.

Releasing properly needs an Apple Developer Program membership: a **Developer ID
Application** certificate in the keychain, and a notarytool keychain profile
created once with

```bash
xcrun notarytool store-credentials "sleeppy-notary" \
    --apple-id <your-apple-id> --team-id <your-team-id>
```

(the password it asks for is an [app-specific
password](https://account.apple.com), not your Apple ID password).

If you already have an App Store Connect API key — see *Uploading to App Store
Connect* above — use that instead and skip the app-specific password entirely:

```bash
xcrun notarytool store-credentials "sleeppy-notary" \
    --key ~/.appstoreconnect/private_keys/AuthKey_<key-id>.p8 \
    --key-id <key-id> --issuer <issuer-id>
```

One credential rather than two, and it is revocable from App Store Connect
rather than tied to an Apple ID password. Either way `xcrun notarytool history`
reports whether the profile exists before `make dmg` needs it.

Then:

```bash
# bump VERSION first
make dmg     # → build/Sleeppy.dmg, signed, notarized and stapled
```

The script fails loudly rather than shipping a half-signed artifact: a
notarization that comes back `Invalid` is an error even though `notarytool`
exits 0 for it, and the closing success line only prints when notarization
actually happened. `ALLOW_UNNOTARIZED=1` skips notarization for local testing —
the result trips Gatekeeper on every Mac but the one that built it, so never
distribute one.

Verify a build with:

```bash
spctl -a -vv build/Sleeppy.app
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
