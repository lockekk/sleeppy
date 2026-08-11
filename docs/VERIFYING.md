# Verifying Sleepy on a Mac

All of this was written on a Linux box, where a macOS-only SwiftPM package
cannot compile. It has since been built on a Mac, and section 0 passes — but
**nothing below section 0 has been observed on real hardware**: not the menu
bar, not a sleep, not a wake, not the sandbox. That is what this list is for,
in the order that stops you wasting time: the compiler first, then behaviour,
then the sandbox question that decides how the app can be distributed.

Work top to bottom. Each section says what to run, what should happen, and what
it means when it doesn't.

---

## 0. It compiles and the tests pass

```bash
make test
```

**Expect:** 117 tests, all passing. This much is confirmed — it compiles and the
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
| Left click again at ~20 | `(20)`, dimmed and bracketed — held, not counting |
| Wait 30 seconds | Still `(20)`. It must not move |
| Left click again | Resumes at `20` and counts down from there, **not** from 30 |
| Right click while paused | Menu reads **Continue Sleep**, with **Cancel Sleep** below it |
| Click **Cancel Sleep** | Icon goes blank, sequence over |

**The point of the feature:** pausing at 20 and resuming has to continue at 20.
If it restarts at 30, the remaining time isn't being carried.

### Pausing after the countdown

Set the countdown to 5 and the stillness window to 3. Click, then keep the mouse
moving until the digits give way to dots (`·`, `··`, `···`).

- Click while the dots are showing → `(·)`.
- Click again → back to dots, still waiting on the mouse.
- Stop moving → it sleeps.

---

## 2. The countdown turns red

With the countdown at 30: digits `30` down to `6` draw in the normal menu bar
colour, `5` through `1` in red. The dots that follow are red too.

Check it in **both** light and dark mode, and with the menu open (right click and
hold) — a red title on a highlighted menu bar item is the one case where
contrast could be poor.

If you'd rather the dots weren't red, that's one line in
`StatusItemController.render`.

---

## 3. Sleeping again after an accidental wake

Turn on **Sleep again after an accidental wake** in Preferences and set **If
untouched for** to `15` seconds — the minimum, so tests take seconds rather than
minutes. Put the real value back when you're done.

The watch is deliberately invisible in the menu bar. What you observe is the
*end* of it: the ordinary countdown appearing on its own, followed by sleep.

### 3a. The wake it should act on

```bash
pmset sleepnow
```

Wait for the screen to go dark, then **tap one key** to wake it — and then don't
touch anything at all. Watch the menu bar.

**Expect:** roughly 15 seconds of nothing, then the countdown appears by itself,
runs down, and the Mac sleeps again.

> If your Mac asks for a password on wake, leave the lock screen alone. Typing
> your password is input, and it will (correctly) call the watch off.

### 3b. Any input calls it off

Same thing, but about 3 seconds after waking, nudge the mouse once.

**Expect:** nothing ever happens. No countdown, no sleep. A single nudge is
enough — that's the rule you asked for.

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

Anything it can't classify is treated as possibly accidental and gets watched,
so an unfamiliar string means "watches too much", never "silently does nothing".

### 3e. A sleep from elsewhere ends the watch

Wake the Mac with a key, then within the cooldown put it to sleep yourself from
the Apple menu. Wake it again with a key and leave it be.

**Expect:** the second wake starts its own fresh 15 seconds. Nothing carries
over from the interrupted one.

---

## 3f. Remote logins are not slept on

**Keep remote logins connected** is on by default. Confirm it is checked.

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
15 seconds and drop you, because typing over SSH is invisible to the input
monitor by design.

Disconnect the SSH session and repeat: the countdown should now appear as
normal, since nobody is out there any more.

> Screen sharing allocates no terminal, so neither source sees it. A screen
> sharing session will still be slept on — a known gap, not a bug to report.

---

## 4. The two sleep routes

This is the part that decides whether the App Store is open to you. The default
route is `pmset`; the fallback is an Apple event to System Events.

### 4a. Each route works on a normal build

```bash
defaults write com.sleepy.app sleepMethod pmset
# quit Sleepy, relaunch it, click the moon
```

**Expect:** sleeps as always, no prompt of any kind.

```bash
defaults write com.sleepy.app sleepMethod applescript
# quit, relaunch, click the moon
```

**Expect:** a consent dialog — *"Sleepy wants to control System Events"* — the
first time only. Allow it, and the Mac sleeps. Sleepy then appears under
**System Settings ▸ Privacy & Security ▸ Automation**.

Then check the failure path, because it's the one users will hit years later:
turn that switch **off** in System Settings and click the moon again.

**Expect:** an alert reading *"Sleepy isn't allowed to control System Events.
Turn Sleepy on in System Settings ▸ Privacy & Security ▸ Automation."*

To test the first-run prompt again from scratch:

```bash
tccutil reset AppleEvents com.sleepy.app
```

Put the default back when you're done:

```bash
defaults write com.sleepy.app sleepMethod auto
```

### 4b. The sandbox question

```bash
ENTITLEMENTS=Resources/SleepyMAS.entitlements make app
codesign -d --entitlements - build/Sleepy.app     # confirm app-sandbox = true
open build/Sleepy.app
```

A sandboxed build has its own container, so it does **not** read
`defaults write com.sleepy.app …`. Its preferences live here:

```bash
defaults write ~/Library/Containers/com.sleepy.app/Data/Library/Preferences/com.sleepy.app.plist \
    sleepMethod pmset
```

Run it three ways and record what happens:

| `sleepMethod` | What it tells you |
|---|---|
| `pmset` | **The key experiment.** If this sleeps the Mac, the sandbox does not block `pmset` and the store is open with no compromise at all. My expectation is that it fails — prove me wrong or right |
| `applescript` | Whether the Apple event route works inside the sandbox. Expect the consent prompt, then sleep |
| `auto` | What a shipped build would do: try `pmset`, fall through on failure. Expect the prompt and a sleep, with no error alert in between |

---

## 5. What the results mean

| Outcome | What it means |
|---|---|
| `pmset` works sandboxed | Store is open, no permission prompt, nothing to give up. Unlikely — but it's a ten-minute test |
| Only `applescript` works sandboxed | Store is reachable at the cost of a consent prompt users can revoke. `auto` already handles it; the code is done, the decision is taste |
| Neither works sandboxed | Store is closed. Ship on GitHub, keep `pmset`, and the Apple event code costs you nothing since `auto` never reaches it |

Whichever it is, the direct build is unaffected: `auto` uses `pmset`, never sends
an Apple event, and never asks the user for anything.

---

## Known gaps

- **Only section 0 has actually been run.** The package compiles and the suite
  passes on a Mac; everything from section 1 down — every behaviour, every
  prompt, every sleep — is hand-verified only.
- The wake-reason strings are matched to wordings I know rather than to your
  hardware — step 3d closes that.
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
