# Changelog

## [0.2.0] — 2026-10-22

- **A click pauses a sleep instead of cancelling it**, and the next click
  carries on from where it stopped. **Cancel Sleep** is in the right-click
  menu.
- **Sleep again after an accidental wake** (off by default). After a wake a
  keyboard or mouse could have caused, Sleeppy waits 10 seconds, or however
  long you set up to 15 minutes, and puts the Mac back to sleep if nothing is
  touched. Any input, a remote login, or a Mac busy with a backup, a download
  or screen sharing calls it off. The lid, the power button, and scheduled or
  network wakes are left alone.
- **Keep awake during SSH sessions** (on by default). A click asks before it
  would cut off somebody logged in from another machine, and an automatic
  sleep stands down instead.
- **Keep Awake** in the menu keeps the Mac from sleeping until you untick it.
  It is off every time Sleeppy launches.
- **Double-click to sleep** (off by default), for when one click is too easy
  to hit.
- The menu bar shows where a sleep is: the countdown, red for its last 5
  seconds, then a cell that fills as the mouse stays still. A paused sleep and
  the wait after a wake show dimmed.
- Menu shortcuts while the menu is open: ⌘S sleeps, ⌘P pauses or continues,
  ⌘C cancels and ⌘K toggles Keep Awake.
- A command line. `Sleeppy probe` shows what Sleeppy sees and never sleeps the
  Mac; `status`, `sleep` and `cancel` talk to the running app.
- **Support Sleeppy…** in the menu opens its Ko-fi page.
- Renamed from Sleepy to Sleeppy. Settings saved under the old name don't
  carry over.
- Sleeppy is free software under the GNU GPL v3.
- Releases are ad-hoc signed and not notarized. After installing, clear the
  quarantine flag once, as the README's Install section shows.
