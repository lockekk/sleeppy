<p align="center">
  <img src="docs/icon.png" alt="Sleeppy" width="112">
</p>

<h1 align="center">Sleeppy</h1>

<p align="center"><b>Puts your Mac to sleep after you've let go of the mouse.</b></p>

<p align="center">
  Click the moon in the menu bar. Sleeppy counts down, waits for the mouse to go still, then sleeps the Mac.<br>
  It can also put a Mac back to sleep after a bumped desk wakes it, or keep one awake while you need it.
</p>

<p align="center">
  <a href="https://github.com/lockekk/sleeppy/releases/latest"><img src="https://img.shields.io/badge/Download-latest%20release-2EA44F?style=for-the-badge&logo=github&logoColor=white" alt="Download"></a>
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#how-to-use">How to use</a> · <a href="#support">Support</a>
</p>

<p align="center">
  <a href="https://github.com/lockekk/sleeppy/releases/latest"><img src="https://img.shields.io/github/v/release/lockekk/sleeppy?style=flat-square&color=blue" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square" alt="License: GPL-3.0"></a>
  <a href="https://ko-fi.com/lockekk"><img src="https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-FF5E5B?style=flat-square&logo=kofi&logoColor=white" alt="Ko-fi"></a>
</p>

## Install

| Your Mac | File | Needs |
|---|---|---|
| Apple silicon or Intel | `Sleeppy_<version>_macos_universal.dmg` from the [latest release](https://github.com/lockekk/sleeppy/releases/latest) | macOS 13 Ventura or later |

1. Open the DMG and drag **Sleeppy** into **Applications**.
2. Open Terminal and run this line once. Run it again after each update.

   ```bash
   xattr -dr com.apple.quarantine /Applications/Sleeppy.app
   ```

   Apple hasn't notarized Sleeppy, so macOS refuses to open a downloaded copy
   until you clear its quarantine flag, and may tell you the app is damaged.
   It isn't.
3. Open Sleeppy from Applications. It has no Dock icon and no window: look for
   the moon in the menu bar.
4. To have it start with your Mac, turn on **Launch at login** in Preferences.

<details>
<summary>Checking the download</summary>

Every release carries a `SHA256SUMS.txt`. Save it in the same folder as the
DMG and run:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

The app is ad-hoc signed, so `codesign -dv /Applications/Sleeppy.app` reports
`Signature=adhoc` and no team.

</details>

<details>
<summary>What Sleeppy asks of your Mac: nothing</summary>

No Accessibility, no Input Monitoring, no Automation, no network access.

Sleeppy notices the mouse with
[`CGEventSource.secondsSinceLastEventType`](https://developer.apple.com/documentation/coregraphics/cgeventsource/1454615-secondssincelasteventtype),
which reports *when* the last mouse event arrived and never what it was. It
sees movement in every app without becoming an input monitor. The wake watch
asks the same question about the keyboard and gets the same kind of answer: a
key was pressed at some point, never which key.

It sleeps the Mac through `IOPMSleepSystem`, the public IOKit call that
`pmset sleepnow` is made of. Its header asks for "root **or the console
user**", and a menu bar app you launched is the console user, so it needs no
privileges, no helper process and no prompt.

It reads hardware events only, so a screen-sharing session or a window manager
moving the cursor won't hold sleep off. Drags count as movement.

</details>

## How to use

- Click the moon. Sleeppy counts down 5 seconds, waits until the mouse has been
  still for 2 seconds, and sleeps. Each movement during that wait restarts the
  full 2 seconds, and if you never stop moving, it never sleeps.
- Click again to pause. The next click carries on from where it stopped, even
  an hour later. To call it off, right-click and choose **Cancel Sleep**.
- Right-click for the menu: Sleep Now, Keep Awake, your last sleep, sleep
  history, Preferences, About, Support Sleeppy and Quit. While it's open, **⌘S** sleeps,
  **⌘P** pauses or continues, **⌘C** cancels, **⌘K** toggles Keep Awake and
  **⌘T** keeps the Mac awake for the time you've set.
- Set both delays in Preferences. **Double-click to sleep** is there too, if
  one click is too easy to hit by accident.
- Turn on **Sleep again if no action for 10 seconds after a wake**, and a Mac
  that a bumped desk or a cat wakes goes back to sleep when nobody touches it.
- Use **Keep Awake** for a long download or a film. Choose **Indefinitely**,
  or **For 2 h 00 min** to stop after a set time. The + and − buttons under
  it set the hours and minutes, up to a day, without closing the menu, and you
  can hold them down or scroll over them. The moon becomes a cup, and the Mac
  won't dim, lock or sleep on its own until the time is up, you click the cup,
  or you choose **Cancel Awake**. Tick **Allow Display Auto Off** for work that needs the Mac
  but not the screen, like an overnight download: the screen dims, turns off
  and locks as usual, and the Mac keeps running.
- With **Keep awake during SSH sessions** on, which is the default, Sleeppy
  asks before a click would cut off somebody logged in from another machine.

<details>
<summary>Why not Apple menu ▸ Sleep?</summary>

It sleeps the Mac the instant you click, while your hand is still on the mouse
on its way back from the menu. That last bit of movement lands in the middle
of the sleep and wakes the Mac straight back up, so you pick Sleep two or three
times, or close the lid instead. Sleeppy's sleep waits for your hand to stop.

</details>

<details>
<summary>Reading the menu bar icon</summary>

During the countdown the icon shows the seconds left, in red for the last 5.
After that it shows one braille cell that fills upward as the mouse stays still
(`⣀ ⣤ ⣶ ⣿`) and drops back to `⣀` when the mouse moves. The cell fills in place
rather than growing, so nothing beside it in the menu bar shifts. While your
hand keeps moving, the cell pulses, to show Sleeppy is still waiting on you.

A paused sleep shows its held value dimmed: `3`, or `⣀` if the countdown had
already finished.

</details>

<details>
<summary>Sleeping again after an accidental wake</summary>

With this on, Sleeppy watches the wakes a keyboard or mouse could have caused.

- If you touch anything (a key, a click, a nudge of the mouse), it stands down
  for good, since somebody is evidently there.
- If the Mac is busy with a backup, a download, an export or a screen-sharing
  session, it stands down too. macOS already tracks that work.
- If nothing is touched for the whole wait (10 seconds unless you change it),
  it runs the normal sleep sequence, and the countdown is your last chance to
  catch it.

It leaves every other wake alone. The lid, the power button and the power
adapter are somebody deciding something, and a scheduled task or a network
wake is none of its business. A wake it can't identify is left alone as well,
because macOS describes wakes in undocumented wording that varies between Macs.

The wait shows in the menu bar, dimmed, as `0:08`, so it doesn't read as a
sleep you asked for. **Cancel Sleep** in the menu calls it off. If something
else sleeps the Mac first, the watch ends there.

</details>

<details>
<summary>Keep Awake</summary>

Keep Awake holds the same power assertions as `caffeinate -di`, or as
`caffeinate -i` with **Allow Display Auto Off** ticked, so anything that lists
what is keeping a Mac awake names Sleeppy. With it ticked, the screen turns off
after the time set in System Settings ▸ Lock Screen, so if that's Never, the
screen stays on anyway, and so it does while another app keeps it on, such as
a browser playing video. Every connected display turns off and on together.
You can tick or untick it while Keep Awake is on.

Clicking the cup only turns it off and puts the moon back, so sleeping the Mac
takes a second click. **Sleep Now** in the menu turns it off and sleeps in one
go, and quitting turns it off too. It is off
every time Sleeppy launches, so a restart never leaves a Mac that refuses to
sleep with nobody remembering why.

A timed Keep Awake ends at a time on the clock, which the menu and the tooltip
show. If the Mac sleeps in the meantime, say with the lid closed, and wakes after
that time, Keep Awake is already off. Choosing **For …** again while it runs
starts the time over from now. Sleeppy remembers the length you set and
whether the display may turn off, not whether Keep Awake was on.

</details>

<details>
<summary>Sleep history</summary>

Sleeppy logs how long each sleep took, so you can see what the waiting costs.
The menu shows the latest one, and **Sleep History** breaks it down:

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

The total runs from your click until Sleeppy tells the Mac to sleep, leaving
out time spent paused. Settling is the part spent waiting for the mouse after
the countdown, and restarts count how often the mouse moved during that wait.

Sleeppy keeps the last 50 sleeps and lists the latest 5. The history stays on
your Mac in Sleeppy's own preferences, and **Clear History** deletes it.

</details>

## If something goes wrong

If macOS says Sleeppy is damaged or can't be opened, run the `xattr` line from
[Install](#install) again. Each download arrives quarantined, so every update
needs it once.

If the Mac doesn't sleep when you expect it to, Sleeppy has usually decided
somebody is still there: the mouse kept moving, someone is logged in over SSH,
or, after a wake, the Mac was busy. To see what Sleeppy sees right now, run this in Terminal.
It only reads and never sleeps the Mac.

```bash
/Applications/Sleeppy.app/Contents/MacOS/Sleeppy probe
```

## Support

Sleeppy is free. If it saves you a few trips back to the Apple menu, you can
buy me a coffee on Ko-fi. **Support Sleeppy…** in the menu goes to the same
page.

<a href="https://ko-fi.com/lockekk"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Support on Ko-fi" height="30"></a>

## Building from source

You need Xcode 15 or later.

```bash
git clone https://github.com/lockekk/sleeppy.git
cd sleeppy
make app && open build/Sleeppy.app
```

[BUILD.md](BUILD.md) covers the rest: the tests, the command line, the sleep
routes, the sandboxed build and releasing.

## Credits and licence

Copyright © 2026 lockekk. Sleeppy is free software under the
[GNU General Public License v3.0](LICENSE). It bundles no third-party code;
[THIRD_PARTY.md](THIRD_PARTY.md) lists what it uses from macOS.
