# Changelog

## [0.3.0] — 2026-12-21

- **Screen Off Now** turns off the display after a countdown and leaves
  Keep Awake unchanged. Right-click the menu bar icon to cancel. Moving the
  mouse can delay screen-off by up to 10 seconds. Once the display goes dark,
  moving the mouse wakes it normally if the Mac is awake.
- Enable **Keep awake after Wake on LAN** to keep the Mac awake indefinitely
  after a magic packet wakes it.

## [0.2.0] — 2026-12-02

- **A click pauses a sleep instead of cancelling it**, and the next click
  carries on from where it stopped. **Cancel Sleep** is in the right-click
  menu.
- **Sleep again after an accidental wake** (off by default). After a wake a
  keyboard or mouse could have caused, Sleeppy waits 10 seconds, or however
  long you set up to 15 minutes, and puts the Mac back to sleep if nothing is
  touched. Any input, a remote login, or a Mac busy with a backup, a download
  or screen sharing calls it off. The lid, the power button, and scheduled or
  network wakes are left alone.
- **Keep awake during SSH sessions** (on by default). Sleeppy asks before a
  sleep would cut off somebody logged in from another machine: when you
  click, when you continue a paused sleep, and again just before the Mac goes
  down. An automatic sleep stands down instead.
- **Keep Awake** in the menu keeps the Mac from sleeping, indefinitely or for
  a set time up to a day. Tick **Allow Display Auto Off** and the screen dims,
  turns off and locks as usual while the Mac keeps running. A click on the cup
  turns Keep Awake off, and it is off every time Sleeppy launches.
- **Double-click to sleep** (off by default), for when one click is too easy
  to hit.
- The menu bar shows where a sleep is: the countdown, red for its last 5
  seconds, then a cell that fills as the mouse stays still. A paused sleep and
  the wait after a wake show dimmed.
- Menu shortcuts while the menu is open: ⌘S sleeps, ⌘P pauses or continues,
  ⌘C cancels, ⌘K toggles Keep Awake and ⌘T keeps the Mac awake for the time
  you've set.
- A command line. `Sleeppy probe` shows what Sleeppy sees and never sleeps the
  Mac; `status`, `sleep` and `cancel` talk to the running app.
- **Support Sleeppy…** in the menu opens its Ko-fi page.
- Renamed from Sleepy to Sleeppy. Settings saved under the old name don't
  carry over.
- Sleeppy is free software under the GNU GPL v3.
- Releases are ad-hoc signed and not notarized. After installing, clear the
  quarantine flag once, as the README's Install section shows.
