# Sleepy

A menu bar app that puts your Mac to sleep **after you've actually stopped touching it**.

<p align="center">
  <img src="docs/icon.png" alt="Sleepy" width="128">
</p>

## The problem

Pick **Apple menu → Sleep** and macOS sleeps *immediately* — while your hand is
still on the mouse, still travelling back from the menu you just clicked. That
last bit of movement lands in the middle of the sleep transition and the Mac
wakes straight back up. You end up doing it two or three times, or closing the
lid instead.

Sleepy replaces that one menu item with a sleep that waits its turn.

## What it does

Click the moon in the menu bar:

1. **Counts down 5 seconds**, so you can let go of the mouse. Moving during the
   countdown is expected and doesn't delay anything.
2. **Waits for 2 seconds of no mouse movement.** Any movement resets the full
   two seconds — a late twitch buys back the whole window, not just what's left
   of it.
3. **Sleeps.**

Click again at any point to **pause**. The countdown holds where it is and the
next click picks it up from exactly there, rather than starting the whole thing
over — pause at 3 seconds left, come back in an hour, and it continues at 3. A
pause taken during the stillness wait resumes still waiting on the mouse. To
call the sequence off entirely, right click and choose **Cancel Sleep**.

If you never stop moving the mouse, it never sleeps — that's the point, you're
still working.

The menu bar icon shows where it is: the countdown as a number, **red** for its
last 5 seconds, then a filling row of dots as stillness accumulates. A paused
sequence shows its held value dimmed and in brackets — `(3)`, or `(·)` if it was
already down to waiting on the mouse.

| Action | Result |
|---|---|
| Left click | Start the sequence · pause a running one · continue a paused one |
| Right click | Menu: Sleep/Pause/Continue, Cancel Sleep, last sleep, sleep history, Preferences…, About, Quit |

Both delays are configurable in Preferences, along with launch at login.

## Sleeping again after an accidental wake

A knocked desk, a cat, a brushed trackpad — the Mac wakes exactly as if you had
sat down, and then stays awake all night. Turn on **Sleep again after an
accidental wake** in Preferences and Sleepy watches the wakes that a keyboard or
mouse could have caused:

- **Touch anything at all** — a key, a click, a nudge of the mouse — and it
  stands down for good. Somebody is evidently here.
- **Touch nothing for the whole cooldown** (2 minutes by default) and it runs
  the normal sleep sequence and puts the Mac back.

Wakes it can attribute to the lid, the power button, the power adapter, a
scheduled task or the network are left alone — those are either deliberate or
none of its business. The wake reason comes from `IOPMrootDomain`, which is
readable without any privileges; the wording is undocumented and varies between
Macs, so anything unrecognised is treated as possibly accidental and watched.

If something else puts the Mac to sleep first — the Apple menu, `pmset`, macOS
idling out on its own — that's a fine outcome and the watch simply ends.

The watch is silent: nothing appears in the menu bar until the cooldown runs out
and the ordinary countdown starts, which is your last chance to catch it.

## Sleep history

Sleepy logs how long each sleep actually took, so you can see what the waiting
is buying you. The right-click menu shows the headline, and **Sleep History**
breaks it down:

```
Last sleep: 7.3s · 7m ago
Sleep History ▸  Today: 4 sleeps · avg 7.8s · longest 12.6s
                 ─────────────────────────────────────────
                 19:24 — 7.3s  (2.3s settling, 1 restart)
                 18:31 — 5.0s  (mouse already still)
                 17:01 — 12.6s (7.6s settling, 3 restarts)
                 15:31 — 6.1s  (1.1s settling)
                 Yesterday 15:45 — 8.4s (3.4s settling, 2 restarts)
                 ─────────────────────────────────────────
                 Clear History
```

Each row is one sleep:

- **Total** — from clicking the icon to the machine being told to sleep. Time
  spent paused is left out; it measures the sleep, not the errand.
- **Settling** — how much of that was spent waiting for the mouse *after* the
  countdown had already finished. This is the part your hand cost you;
  `mouse already still` means it cost nothing.
- **Restarts** — how many times the mouse moved during that wait, each one
  buying back the whole stillness window.

The last 50 sleeps are kept, the menu lists the most recent 5, and the summary
covers the current calendar day. Nothing leaves your Mac — it's a small JSON
blob in the app's own preferences, and **Clear History** removes it.

## Install

Download the DMG from [Releases](https://github.com/lockekk/sleepy/releases),
drag Sleepy to Applications, and launch it. It's signed and notarized, so it
opens without any Gatekeeper detour.

There's no Dock icon and no window — look for the moon in the menu bar.

To have it always available, turn on **Launch at login** in Preferences.

### Or build it yourself

Requires Xcode 15+ (macOS 13+ to run):

```bash
git clone https://github.com/lockekk/sleepy.git
cd sleepy
make app        # → build/Sleepy.app
open build/Sleepy.app
```

## Permissions

**Sleepy asks for nothing.** No Accessibility, no Input Monitoring, no
Automation, no sandbox exceptions, no network access.

It detects mouse movement with
[`CGEventSource.secondsSinceLastEventType`](https://developer.apple.com/documentation/coregraphics/cgeventsource/1454615-secondssincelasteventtype),
which reports *when* the last mouse event arrived but never what it was — so
Sleepy sees movement in every app without becoming an input monitor. The wake
watch asks the same API about the keyboard as well, and gets the same kind of
answer: that a key was pressed at some point, never which one.

Sleep itself goes through `IOPMSleepSystem`, the public IOKit call that
`/usr/bin/pmset sleepnow` is made of — its header asks for "root **or the
console user**", and a menu bar app you launched is the console user. No
privileges, no subprocess, no consent prompt.

Movement is read from hardware events only, so a screen-sharing session or a
window manager warping the cursor won't hold sleep off. Drags count as
movement — a slow drag would otherwise read as a perfectly still mouse.

### The other sleep routes

There are two more, kept as fallbacks and not expected to run: `/usr/bin/pmset
sleepnow` as a subprocess, and an Apple event asking System Events to do it. The
last one costs a consent prompt on first use and an entry in Privacy & Security
▸ Automation that can be revoked later, which is why it is last.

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

### The App Store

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

## Development

`./run_task.sh` wraps all of this in a menu — builds with options, the sandboxed
build, switching the sleep route, and the wake-reason probe. Run it bare for the
menu, or name a task: `./run_task.sh sandbox`, `./run_task.sh 2f`.
`./run_task.sh cli` prints what the readers currently see, and sleeps nothing.

[docs/VERIFYING.md](docs/VERIFYING.md) is the checklist for testing a change on
a real Mac — the sleep sequence, the wake watch, and the three sleep routes.
[docs/APP_STORE.md](docs/APP_STORE.md) is what survives the App Sandbox, and why
the store is open.

```bash
make test     # run the test suite
make app      # build build/Sleepy.app (universal, ad-hoc signed)
make run      # build and launch
make icon     # regenerate Resources/AppIcon.icns from scripts/make_icon.swift
make dmg      # signed + notarized DMG (see below)
make clean
```

The project is a plain SwiftPM package — no `.xcodeproj`, no dependencies.
`swift build` and `swift test` work directly.

### Layout

| Path | What's in it |
|---|---|
| `Sources/SleepyCore/` | The state machine and its system interfaces. No AppKit UI, fully tested. |
| `Sources/Sleepy/` | The AppKit shell: status item, preferences window, login item. |
| `Tests/SleepyCoreTests/` | 161 tests covering the sleep sequence, pause and resume, the driver, the wake watch, sleep routing, history, preference clamping, and command-line parsing. |
| `scripts/` | Bundle assembly, signing/notarization, icon generation. |

`SleepCoordinator` takes time and mouse-idle age as *arguments* rather than
reading them, so a complete arm → countdown → settle → sleep sequence runs in
the test suite in microseconds and never touches the real machine.

### Releasing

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

## License

None. This is a private project: all rights reserved, no permission granted to
use, copy, modify or distribute it.
