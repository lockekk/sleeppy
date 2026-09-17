# Sleeppy

A menu bar app that puts your Mac to sleep **after you've actually stopped touching it**.

<p align="center">
  <img src="docs/icon.png" alt="Sleeppy" width="128">
</p>

## The problem

Pick **Apple menu → Sleep** and macOS sleeps *immediately* — while your hand is
still on the mouse, still travelling back from the menu you just clicked. That
last bit of movement lands in the middle of the sleep transition and the Mac
wakes straight back up. You end up doing it two or three times, or closing the
lid instead.

Sleeppy replaces that one menu item with a sleep that waits its turn.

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
last 5 seconds, then a single cell filling upward — `⣀ ⣤ ⣶ ⣿` — as stillness
accumulates, dropping back to `⣀` the moment the mouse moves. It fills rather
than grows, so the icon never changes width and nothing beside it shifts. While
your hand stays on the mouse the cell **pulses** instead of sitting there: the
window is being bought back as fast as it's spent, and a still readout would
look like the app had stopped rather than like it was waiting for you. A
paused sequence shows its held value dimmed — `3`, or `⣀` if it was already
down to waiting on the mouse.

| Action | Result |
|---|---|
| Left click | Start the sequence · pause a running one · continue a paused one |
| Right click | Menu: Sleep/Pause/Continue, Cancel Sleep, Keep Awake, last sleep, sleep history, Preferences…, About, Quit |

The menu carries shortcuts, live while it's open: **⌘S** to sleep, **⌘P** to
pause and to continue, **⌘C** to cancel, **⌘K** to keep the Mac awake, plus the
usual **⌘,** and **⌘Q**. These
are menu key equivalents, not system-wide hotkeys — they work with the menu in
front of you, not from another app. (Cancel would rather be ⌘. , but macOS reads
that as Escape while a menu is open and closes the menu instead.)

Both delays are configurable in Preferences, along with launch at login.

### If one click is too easy to hit

Turn on **Double-click to sleep** in Preferences and starting a sleep takes two
clicks — as does continuing a paused one, since that's starting it again.
Pausing stays a single click either way: a sleep already coming should never be
harder to call off than it was to set going. The tooltip on the moon says which
gesture it's currently waiting for.

## Sleeping again after an accidental wake

A knocked desk, a cat, a brushed trackpad — the Mac wakes exactly as if you had
sat down, and then stays awake all night. Turn on **Sleep again after an
accidental wake** in Preferences and Sleeppy watches the wakes that a keyboard or
mouse could have caused:

- **Touch anything at all** — a key, a click, a nudge of the mouse — and it
  stands down for good. Somebody is evidently here.
- **If the Mac is working** — a backup, a download, an export, a screen-sharing
  session — it stands down too. macOS already tracks this, and a machine with
  nobody at the desk is not the same thing as an idle one.
- **Touch nothing for the whole cooldown** (10 seconds by default) and it runs
  the normal sleep sequence and puts the Mac back.

Every other wake is left alone. The lid, the power button and the power adapter
are somebody deciding something; a scheduled task or the network is none of its
business. So is a wake it cannot read at all: the reason comes from
`IOPMrootDomain`, which is readable without any privileges, but the wording is
undocumented and varies between Macs, and a wake nobody can name is not evidence
of a knocked desk. Only a wake this can positively attribute to a keyboard or a
mouse starts the cooldown.

If something else puts the Mac to sleep first — the Apple menu, `pmset`, macOS
idling out on its own — that's a fine outcome and the watch simply ends.

The watch counts down in the menu bar while it runs — dimmed, as `2:34`, so it
doesn't read as a sleep you asked for. Touching anything clears it, and **Cancel
Sleep** in the right-click menu calls it off without touching the keyboard. When
it reaches zero the ordinary countdown starts, which is your last chance to catch
it.

## Keeping it awake

The opposite switch, for the times you want the Mac to stay up: **Keep Awake**
in the right-click menu. Tick it and the moon becomes a cup, and the Mac will
not dim, lock or doze off on its own until you untick it — a long download, a
build, a recipe on the counter, a film.

It holds the same power assertion `caffeinate -di` does, so anything that lists
what is keeping a Mac awake will name Sleeppy as the reason rather than leaving
you guessing.

Two things end it deliberately. Clicking the moon to sleep turns it off first —
asking for a sleep outranks asking to stay up — and so does quitting. It is
**always off when Sleeppy launches**: a Mac that quietly refuses to sleep after
a restart, with nobody left to remember why, is the problem this app is for.

## Sleep history

Sleeppy logs how long each sleep actually took, so you can see what the waiting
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

Download the DMG from [Releases](https://github.com/lockekk/sleeppy/releases),
drag Sleeppy to Applications, and launch it. It's signed and notarized, so it
opens without any Gatekeeper detour.

There's no Dock icon and no window — look for the moon in the menu bar.

To have it always available, turn on **Launch at login** in Preferences.

To build it from source instead, see [BUILD.md](BUILD.md).

## Permissions

**Sleeppy asks for nothing.** No Accessibility, no Input Monitoring, no
Automation, no sandbox exceptions, no network access.

It detects mouse movement with
[`CGEventSource.secondsSinceLastEventType`](https://developer.apple.com/documentation/coregraphics/cgeventsource/1454615-secondssincelasteventtype),
which reports *when* the last mouse event arrived but never what it was — so
Sleeppy sees movement in every app without becoming an input monitor. The wake
watch asks the same API about the keyboard as well, and gets the same kind of
answer: that a key was pressed at some point, never which one.

Sleep itself goes through `IOPMSleepSystem`, the public IOKit call that
`/usr/bin/pmset sleepnow` is made of — its header asks for "root **or the
console user**", and a menu bar app you launched is the console user. No
privileges, no subprocess, no consent prompt.

Movement is read from hardware events only, so a screen-sharing session or a
window manager warping the cursor won't hold sleep off. Drags count as
movement — a slow drag would otherwise read as a perfectly still mouse.

## Building and hacking on it

[BUILD.md](BUILD.md) covers the rest: building, the test suite, the command
line, the sandboxed App Store build, the three sleep routes, and releasing.

## License

None. This is a private project: all rights reserved, no permission granted to
use, copy, modify or distribute it.
