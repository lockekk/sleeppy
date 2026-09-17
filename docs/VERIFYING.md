# Verifying Sleeppy on a Mac

All of this was written on a Linux box, where a macOS-only SwiftPM package
cannot compile. It has since been built on a Mac, and section 0 passes — but
**almost nothing below section 0 has been observed on real hardware**: not the
menu bar, not a sleep, not a wake. That is what this list is for, in the order
that stops you wasting time: the compiler first, then behaviour, then the
sandbox.

The exception is the sandbox reachability question, which has since been
measured directly and written up in [APP_STORE.md](APP_STORE.md). Sections 4 and
5 are what is left of it: one click that a read-only probe was not allowed to
perform.

Work top to bottom. Each section says what to run, what should happen, and what
it means when it doesn't.

---

## 0. It compiles and the tests pass

```bash
make test
```

**Expect:** 179 tests, all passing. This much is confirmed — it compiles and the
suite is green on an Apple Silicon Mac, so the IOKit bridging in
`WakeReason.swift` and the `NSGridView` row indices in
`PreferencesWindowController.swift` are past the compiler at least.

Nothing below this line is meaningful until this passes on your machine too.

```bash
make run        # build and launch; look for the moon in the menu bar
```

Quit any older copy first — two instances means two icons and two countdowns.

---

## 1. Click to pause, click again to continue

Set **Wait before sleeping** to 30 seconds in Preferences first, so there's room
to work in.

| Step | Expect |
|---|---|
| Left click the moon | Countdown appears: `30`, counting down |
| Left click again at ~20 | `20`, dimmed — held, not counting |
| Wait 30 seconds | Still a dimmed `20`. It must not move |
| Left click again | Resumes at `20` and counts down from there, **not** from 30 |
| Right click while paused | Menu reads **Continue Sleep**, with **Cancel Sleep** below it |
| Click **Cancel Sleep** | Icon goes blank, sequence over |

**The point of the feature:** pausing at 20 and resuming has to continue at 20.
If it restarts at 30, the remaining time isn't being carried.

### Pausing after the countdown

Set the countdown to 5 and the stillness window to 3. Click, then keep the mouse
moving until the digits give way to the filling cell (`⣀`, `⣤`, `⣶`, `⣿`).

- Click while the cell is showing → a dimmed `⣀`.
- Click again → back to the cell, still waiting on the mouse.
- Stop moving → it sleeps.

**Watch the icons to the left of the moon.** The cell fills instead of growing,
so nothing in the menu bar may shift while the mouse is moving — a twitch drops
the level back to `⣀` and that must not move anything.

**Keep the mouse moving and watch the cell itself.** It should pulse — solid,
faded, solid, about twice a second — for as long as input keeps arriving, and go
solid within half a second of your hand coming off. A pinned window is the case
that matters: keep moving continuously, so the level never climbs, and the pulse
is the only thing saying the app is still listening. It must never pulse while
the level is actually climbing.

### Menu shortcuts

Right click the moon and drive it from the keyboard, without releasing to a
mouse click.

| Menu state | Key | Expect |
|---|---|---|
| Idle | **⌘S** | Menu closes, countdown starts |
| Counting | **⌘P** | Held, dimmed — the item read **Pause Sleep** |
| Paused | **⌘P** | Continues from where it was held |
| Anything running | **⌘C** | Sequence over, icon blank |

The key follows the verb on the item, so the shortcut shown beside it is always
the one that does what the item says. They are live only while the menu is open:
pressing ⌘S with the menu closed must do **nothing**, from any app.

Cancel is **⌘C** and not the ⌘. it ought to be. Every key here is live only
while the menu is tracking, and during tracking macOS reads ⌘. as Escape and
dismisses the menu — an item holding it is never reached. If you try ⌘. and see
the menu close with nothing cancelled, that is the system, not this app.

### Double-click to sleep

Tick **Double-click to sleep** in Preferences. The setting only guards the way
*in*, so the asymmetry is the thing to check.

| Step | Expect |
|---|---|
| Single click the moon | Nothing at all. No countdown |
| Double click | Countdown starts |
| Single click while counting | Pauses — one click, same as ever |
| Single click while paused | Nothing. It stays held |
| Double click while paused | Continues from where it was held |
| Hover the moon while idle | Tooltip reads "double-click to sleep" |
| Right click → **Sleep Now** | Arms on that one selection — the menu never asks twice |

Then untick it and confirm a single click arms again. With it off, a double
click is *one* action, not two: it starts the sequence and must not pause it
half a second later.

---

## 2. The countdown turns red

With the countdown at 30: digits `30` down to `6` draw in the normal menu bar
colour, `5` through `1` in red. The cell that follows is red too, at every
level.

Check it in **both** light and dark mode, and with the menu open (right click and
hold) — a red title on a highlighted menu bar item is the one case where
contrast could be poor.

If you'd rather the cell weren't red, that's one line in
`StatusItemController.apply`.

---

## 3. Sleeping again after an accidental wake

Turn on **Sleep again after an accidental wake** in Preferences and set **If
untouched for** to `10` seconds — the minimum, so tests take seconds rather than
minutes. Put the real value back when you're done.

The watch shows in the menu bar as a dimmed `m:ss` — `0:15` down to `0:01` at
this setting. It is the readout to watch: the ordinary countdown that follows is
only the last five seconds of the sequence.

### 3a. The wake it should act on

```bash
pmset sleepnow
```

Wait for the screen to go dark, then **tap one key** to wake it — and then don't
touch anything at all. Watch the menu bar.

**Expect:** a dimmed `0:15` appears beside the moon and counts down to `0:01`,
then the ordinary countdown takes over — bare seconds, red — and the Mac sleeps
again.

> If your Mac asks for a password on wake, leave the lock screen alone. Typing
> your password is input, and it will (correctly) call the watch off.

### 3b. Any input calls it off

Same thing, but about 3 seconds after waking, nudge the mouse once.

**Expect:** the `m:ss` readout disappears within a second of the nudge and
nothing else ever happens — no countdown, no sleep. A single nudge is enough,
which is the rule you asked for; the readout vanishing is how you can tell it
was heard.

### 3c. The wake it should ignore

Sleep the Mac, then wake it with the **lid** (laptop) or the **power button**.

**Expect:** nothing happens, no matter how long you leave it. Deliberate wakes
are left alone.

If it *does* start a countdown, your Mac reports lid or power-button wakes with
wording the matcher doesn't recognise — which is what the next step is for.

### 3d. Confirm the wake reason on your hardware

Right after a wake, before anything else:

```bash
ioreg -n IOPMrootDomain -r -d 1 | grep -i "wake"
pmset -g log | grep -iE "wake from|due to" | tail -20
```

**Send me both outputs**, from a HID wake and from a lid/power-button wake. The
strings are undocumented and differ between Intel and Apple Silicon; the
classifier in `WakeReason.swift` is matched to the wordings I know, and yours is
the one that matters. `Wake Type: HID Activity` and `Wake Reason: EC.LidOpen`
are the two shapes it most wants to see.

One wording from this Mac is already in hand, read off `IOPMrootDomain` during
the sandbox probe:

```
Wake Type:   ""
Wake Reason: "smc.sysState.Wake(0x70070000) enet SMC.OutboxNotEmpty
              nub-spmi-a0.0x0B Enet.MagicPacket"
```

A Wake on LAN magic packet, with no wake type at all to go with it. Until `enet`
was added to the network reasons this classified as `.unknown`, which at the
time was watched — so a Mac woken remotely in order to be worked on was a
candidate for being put straight back to sleep a minute later. That is now a
test (`testEthernetMagicPacketWakeIsNetworkNotUnknown`), but the live behaviour
is still worth confirming: wake this Mac with a magic packet, leave it alone, and
**expect no countdown, ever**.

Only `.hid` is watched, so an unfamiliar string now means the opposite of what
it used to: the feature **silently does nothing**, rather than watching too
much. That is the deliberate trade — a machine is never slept on the strength of
a wake nobody could read — and it is why this step matters. If §3a produced no
countdown on your hardware, run `probe --json` and look at `wakeReason`. Anything
but `hid` there is the explanation, and the string in §3d is what needs adding.

### 3e. A busy Mac is not slept on

The watch stands down for work in progress, not just for people. Nothing about
this needs a sleep to check — `probe` prints what the watcher would see:

```bash
build/Sleeppy.app/Contents/MacOS/Sleeppy probe | grep "machine busy"
```

Read it three times: idle, then during a Time Machine backup (or any large
download, or an export), then with a screen-sharing session open from another
machine.

**Expect:** `no` when idle, `yes — backupd: …` during the backup, `yes` with a
screen-sharing session live. Then, with something running, wake the Mac with a
key and leave it alone past the cooldown — **expect no countdown at all**.

Two things to look at rather than past:

- **`(N ignored as bookkeeping)` is normal and is not a bug.** `powerd` holds
  `PreventUserIdleSystemSleep` named "Powerd - Prevent sleep while display is
  on" whenever the screen is lit. It is excluded by owner, because counting it
  would stand the watch down on every wake there has ever been.
- **If `machine busy:` reads `yes` on a Mac doing nothing**, that is the thing
  to report. The line names the owner, which is the whole diagnosis. `sharingd`
  holding `Handoff` is the one already known and already excluded: it is up at
  every wake for minutes at a time, and counting it stopped the feature firing
  at all until 2026-08-15. Anything *else* holding one across a whole cooldown
  would make the feature look broken in exactly the same way, and the fix is
  the same — read the owner and name, decide whether it is work, add it to
  `SleepAssertion.bookkeepingNames` if it is not.

### 3e2. A sleep from elsewhere ends the watch

Wake the Mac with a key, then within the cooldown put it to sleep yourself from
the Apple menu. Wake it again with a key and leave it be.

**Expect:** the second wake starts its own fresh 10 seconds. Nothing carries
over from the interrupted one.

---

## 3f. Remote logins are not slept on

**Keep awake during SSH sessions** is on by default. Confirm it is checked.

The detection half is confirmed working: on an Apple Silicon Mac with one SSH
session open, `SystemRemoteSessionMonitor` returned exactly that session and
its address, and ignored the console and four local ttys. What has *not* been
observed is either behaviour it drives — both need a second machine.

From another machine, `ssh` into this one and leave the session sitting there.

| Step | Expect |
|---|---|
| Click the moon locally | An alert naming the address you connected from, with **Sleep Anyway** and **Cancel** |
| Press Return | Cancels — Return is deliberately bound to Cancel, not to sleeping |
| Click **Cancel** | No countdown starts at all |
| Click the moon, then **Sleep Anyway** | Normal countdown, normal sleep |
| Uncheck the preference, click the moon | No alert; sleeps as it did before |

Then the silent half, which is the one that matters at 3am. Re-check the
preference, turn on **Sleep again after an accidental wake** with a 15-second
cooldown, `pmset sleepnow`, wake with a key, and **do not touch anything** —
but keep the SSH session open and type something in it every few seconds.

**Expect:** no countdown, ever. Without this feature the Mac would sleep after
10 seconds and drop you, because typing over SSH is invisible to the input
monitor by design.

Disconnect the SSH session and repeat: the countdown should now appear as
normal, since nobody is out there any more.

> Screen sharing allocates no terminal, so neither source sees it. The
> automatic path stands down for one anyway, because screen sharing holds a
> sleep assertion (§3e) — but a **clicked** sleep will still cut the session
> off with no alert, since nothing here can name who is on the other end. A
> known gap, not a bug to report.

---

## 3g. Launch at login survives a reboot

The one setting that has to outlive the app, and the only one no test can
reach — `SMAppService` needs a real signed bundle in a real location. Fifteen
minutes, once, before submitting.

Do it on a build installed the way a user gets one: from the `.pkg` into
`/Applications`, not from `build/`.

1. Open Preferences, tick **Launch at login**.
2. **Expect** either nothing at all (it worked), or a sheet saying macOS needs
   to approve it, with an **Open Login Items** button. Both are correct; which
   one appears depends on whether this app has been approved before.
3. If the sheet appeared, click the button and confirm it lands on System
   Settings ▸ General ▸ Login Items with Sleeppy listed.
4. Confirm Sleeppy is listed and switched on there.
5. **Reboot.** Log in, wait, and confirm the moon reappears in the menu bar
   without you launching anything.
6. Untick the box. Confirm Sleeppy disappears from that System Settings list.

**The failure to watch for** — and the one this section exists because of — is
the box **unticking itself** with no message. That is registration succeeding
while approval is still pending, and it is what the code now handles: the box
stays ticked and the sheet explains. If you ever see it spring back silently,
that is a real bug, not the system being awkward.

Anything the app says here should quote macOS. If an alert asserts a *reason* —
that the build is unsigned, that it is in the wrong folder — that wording has
crept back in and is wrong for an App Store install.

## 3h. Keep Awake holds the Mac up, and lets go again

Five minutes, and the only part that needs a human is the menu and the icon —
the assertion itself is readable from a terminal, which is what makes this
cheap.

1. Right click the moon and choose **Keep Awake**.
2. **Expect** the moon to become a cup, and a tick beside the menu item.
3. In a terminal:

   ```bash
   pmset -g assertions | grep -i sleeppy
   ```

   **Expect** two lines, `PreventUserIdleDisplaySleep` and
   `PreventUserIdleSystemSleep`, both named `Sleeppy — Keep Awake`.
4. Leave the Mac alone past its display-sleep timeout (System Settings ▸ Lock
   Screen). **Expect** the screen still lit.
5. Untick **Keep Awake**. **Expect** the cup back to a moon, and the `pmset`
   command above to print nothing.
6. Tick it again, then **click the moon to sleep**. **Expect** the tick and the
   cup to go as the countdown starts — asking for a sleep outranks asking to
   stay up — and the assertions to be gone when the Mac comes back.
7. Quit Sleeppy while it is ticked, relaunch, and confirm it comes back
   **unticked** with no assertion held.

**The failure to watch for** is step 5 or 6 leaving an assertion behind. A held
assertion outlives the menu item that explains it, and a Mac that will not sleep
with nothing on screen saying why is the exact complaint this app answers.

Step 7 is not a nicety: the switch is deliberately not persisted, and a build
that remembered it would keep a Mac awake across a restart with no visible cause.

---

## 4. The three sleep routes

This used to be the part that decided whether the App Store was open. It no
longer decides anything — [APP_STORE.md](APP_STORE.md) answers that, and the
answer is yes with nothing given up. What is left here is confirming that each
route really sleeps a real Mac, which is the one thing that document argues from
evidence rather than having watched.

`auto` tries `IOPMSleepSystem`, then `pmset`, then an Apple event to System
Events. Only the first should ever run.

### 4a. Each route works on a normal build

```bash
defaults write com.lockekk.sleeppy sleepMethod iokit
# quit Sleeppy, relaunch it, click the moon
```

**Expect:** sleeps, no prompt of any kind. **This is the one that matters** — it
is what ships, in both the direct build and any store build, and it is the route
that has never been watched working. If it fails, `auto` would have silently
fallen through to `pmset` and you would never have known.

```bash
defaults write com.lockekk.sleeppy sleepMethod pmset
# quit, relaunch, click the moon
```

**Expect:** sleeps as always, no prompt of any kind.

```bash
defaults write com.lockekk.sleeppy sleepMethod applescript
# quit, relaunch, click the moon
```

**Expect:** a consent dialog — *"Sleeppy wants to control System Events"* — the
first time only. Allow it, and the Mac sleeps. Sleeppy then appears under
**System Settings ▸ Privacy & Security ▸ Automation**.

Then check the failure path, because it's the one users will hit years later:
turn that switch **off** in System Settings and click the moon again.

**Expect:** an alert reading *"Sleeppy isn't allowed to control System Events.
Turn Sleeppy on in System Settings ▸ Privacy & Security ▸ Automation."*

To test the first-run prompt again from scratch:

```bash
tccutil reset AppleEvents com.lockekk.sleeppy
```

Put the default back when you're done:

```bash
defaults write com.lockekk.sleeppy sleepMethod auto
```

### 4b. The sandbox question — **answered 2026-08-12**

`iokit` slept an Apple Silicon Mac running macOS 26.5.2 from a build signed with
`Resources/SleeppyMAS.entitlements` and nothing else. No consent prompt, no
subprocess, no root. The sandboxed build recorded the sleep in its own
container, and with the method forced to `iokit` no fallback is constructed, so
`IOPMSleepSystem` is the only thing that can have done it. `docs/APP_STORE.md`
carries the reasoning; this section is kept as the way to reproduce it.

```bash
ENTITLEMENTS=Resources/SleeppyMAS.entitlements make app
codesign -d --entitlements - build/Sleeppy.app     # confirm app-sandbox = true
open build/Sleeppy.app
```

A sandboxed build has its own container, so it does **not** read
`defaults write com.lockekk.sleeppy …`. Its preferences live here:

```bash
defaults write ~/Library/Containers/com.lockekk.sleeppy/Data/Library/Preferences/com.lockekk.sleeppy.plist \
    sleepMethod pmset
```

Everything except the sleep itself has already been measured, sandboxed against
unsandboxed, and written up in [APP_STORE.md](APP_STORE.md): the power
management connection opens, `CGEventSource` works, the wake reason reads, and
`utmpx` comes back empty while the power-assertion fallback still finds a remote
login. What is left for a human is one click:

| `sleepMethod` | What it tells you |
|---|---|
| `iokit` | **The key experiment.** The sandboxed build should sleep with no prompt at all. The connection is proven to open; this is the sleep command itself, which no probe is allowed to send |
| `auto` | What a store build would do. Expect the same thing, since it stops at the first rung — a consent prompt here means `iokit` failed and fell all the way through, and that is a finding |

Also confirm, in the sandboxed build, that the **remote-login alert** still
appears with an SSH session open — but note it **cannot name the host**, because
`utmpx` is out of reach and the fallback only knows that somebody is there.
Check the wording reads sensibly with nothing to name; §3f above expects an
address, and a store build will never have one.

### 4c. The sandbox diff, without signing a throwaway probe

`Sleeppy probe` reads the same three sources the app does and prints what they
returned. It lives inside the bundle, so running it out of a sandboxed bundle
and out of a normal one is the whole experiment `docs/APP_STORE.md` had to sign
a one-off binary for:

```bash
ARCHS="arm64" make app
build/Sleeppy.app/Contents/MacOS/Sleeppy probe --json > /tmp/plain.json

ENTITLEMENTS=Resources/SleeppyMAS.entitlements ARCHS="arm64" ./scripts/build_app.sh
build/Sleeppy.app/Contents/MacOS/Sleeppy probe --json > /tmp/sandboxed.json

diff /tmp/plain.json /tmp/sandboxed.json
```

**Expect** exactly one interesting difference, with an SSH session open:
`remoteSessions` names a host in the plain build and carries an empty host in
the sandboxed one — `utmpx` out of reach, the power assertion still answering.
`wakeReason` and `secondsSinceInput` should read the same on both sides.

A difference anywhere else is a finding: it means a reading the app depends on
does not survive the sandbox, and `docs/APP_STORE.md` is out of date.

> The preferences differ too, and that is not a finding — a sandboxed build
> reads its own container. See the note in §4b.

---

## 5. What the results mean

| Outcome | What it means |
|---|---|
| `iokit` works sandboxed | The expected result, and the one the evidence points to. Store is open: no prompt, no exception entitlement, nothing given up |
| `iokit` fails, `pmset` works sandboxed | Store still open — `pmset` proved reachable inside the sandbox too — but shelling out is the weaker story at review. Worth understanding why the direct call failed before shipping either |
| Only `applescript` works sandboxed | Both IOKit reads contradicted; re-read `application.sb` before believing it. Store reachable at the cost of a revocable consent prompt and a temporary exception put back |
| Nothing works sandboxed | Store is closed. Ship on GitHub and keep the chain as it is |

Whichever it is, the direct build is unaffected: `auto` sleeps through
`IOPMSleepSystem`, never sends an Apple event, and never asks the user for
anything.

---

## 6. The command line

Everything here except §6c is safe to run at any time and sleeps nothing, so it
is the part an agent can drive unattended.

```bash
B=build/Sleeppy.app/Contents/MacOS/Sleeppy
```

### 6a. Reading (confirmed working)

```bash
$B probe            # what the three readers see, and what a click would do
$B probe --json
$B status           # is the app running, and how is it configured
$B help
```

**Expect** exit 0 from all of them, and `probe` to agree with what you know: an
open SSH session should show under `remote sessions`, and `would sleep now`
should then read `NO`. This has been run on an Apple Silicon Mac and behaved,
including the refusal — with one session open from `100.73.115.106` it declined
and named the address.

### 6b. Rehearsing a sleep (confirmed working)

`--dry-run` runs both stages on the real clock, watching the real mouse, and
swaps out only the last step. Nothing sleeps.

```bash
$B sleep --dry-run --countdown 2 --quiet 1
```

| Expect | Meaning |
|---|---|
| `would sleep now — nothing was slept`, exit 0 | Both stages completed |
| `timed out …`, exit 4 | With `--timeout`, the mouse never settled |
| `Refusing: … remote session open`, exit 3 | Somebody is logged in remotely |

Keep a hand on the mouse through the stillness window and `restarts` should
climb — that is the quiet window being bought back, which is the behaviour §1
tests by eye.

**The refusal is checked before the rehearsal**, deliberately: a dry run that
skipped the guard would report "would sleep" for a sequence a real run would
have declined.

### 6c. Driving the app — needs a human, and sleeps the Mac

**This one really sleeps.** Do not run it over SSH, and do not let an agent run
it. Everything above is inert; this is not.

```bash
open build/Sleeppy.app      # the CLI drives the running app, so it must be up
$B sleep --countdown 30
```

| Step | Expect |
|---|---|
| Run the command | Prints `Armed.`, exits 0 immediately |
| Look at the menu bar | A countdown from 30, identical to a click |
| `$B cancel` | Icon goes blank, nothing sleeps |
| Run it again, leave it | Sleeps at zero, and the sleep appears in **Sleep History** |

The last row is what makes this worth having as a URL rather than a second
sleeper in the CLI process: the sleep happens inside the signed bundle, on the
same path a click takes, and it is logged like one.

With an SSH session open, `$B sleep` should exit 3 without arming anything, and
`$B sleep --yes` should arm without raising a dialog.

**Not yet observed:** every row of §6c. The URL scheme is registered in the
built bundle and the handler is wired to the same `driver.arm()` a click uses,
but no CLI-driven sleep has been watched happen.

---

## Known gaps

- **Only section 0 and the reachability half of section 4 have actually been
  run.** The package compiles and the suite passes on a Mac, and every system
  reading the app depends on has been measured on both sides of the sandbox
  ([APP_STORE.md](APP_STORE.md)). Everything else — every behaviour, every
  prompt, every sleep — is hand-verified only.
- **No sleep has ever been observed**, by any of the three routes. The one that
  ships, `IOPMSleepSystem`, is the newest and least watched of them; what is
  proven is that its connection opens, sandboxed and not.
- The CLI's read-only half is confirmed on hardware (§6a, §6b), including a
  live refusal with an SSH session open. **No CLI-driven sleep has been
  observed** (§6c): the URL scheme is registered and the handler calls the same
  `driver.arm()` a click does, but the round trip has not been watched.
- Remote-login detection loses `utmpx` inside the sandbox and falls back to the
  power assertion, which cannot name a host. The alert's wording has not been
  seen in that state.
- The wake-reason strings are matched to wordings I know rather than to your
  hardware — step 3d closes that. Since only `.hid` is watched, a wording this
  does not recognise means the feature never fires at all, and says nothing
  about it: `probe --json` reporting anything but `"wakeReason": "hid"` after a
  keyboard wake is the whole diagnosis.
- Remote-login detection is confirmed against a live SSH session; the alert it
  raises and the stand-down it triggers are not, since both need a second
  machine to log in from. Section 3f is that test.
- Screen sharing is not covered by the remote-login check, and its synthetic
  cursor movement is invisible to the input monitor too — so a screen sharing
  session can still be slept on. It needs a different signal.
- The 1.5-second grace at the start of a watch is my choice, not your spec: the
  events that did the waking arrive around the notification, and without it the
  watch would abort on its own trigger. If your Mac's knocks produce a longer
  tail than that, this is the number to raise (`WakeWatcher.wakeEventGrace`).
