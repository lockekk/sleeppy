# Changelog

## [Unreleased]

- Sleepy answers to a command line: `probe`, `status`, `sleep`, `cancel`. The
  app had none, so the only way to ask what its readers made of this particular
  Mac was to write a throwaway test, print, and delete it — a ritual
  `CLAUDE.md` had institutionalised. `probe` calls the same three readers the
  app does and prints the verdict, which is the part that can actually be wrong:
  the wake-reason strings are undocumented and differ between Macs, and
  `run_task.sh probe` only ever showed the raw strings, never the classification.
  `--json` makes it assertable.

  `sleep` is a click: unflagged it inherits your preferences, and
  `--countdown`, `--quiet`, `--method` and `--timeout` override them within the
  same ranges the preferences window clamps to. Two departures from the GUI,
  both deliberate. A remote login is a **refusal** rather than a prompt — there
  is no modal to show, the menu bar's dialog defaults to Cancel, and exiting 3
  makes the automatable path the safe one. And `--dry-run` runs both stages
  against the real clock and the real mouse, swapping out only the last step, so
  a sequence can be exercised end to end without sleeping anything and without a
  running app.

  A real sleep is handed to the running app through a `sleepy://` URL rather
  than performed in the CLI process. Sleeping in-process would have raced a
  second countdown against the one in the menu bar, and — the reason that
  settled it — a bare binary run from a terminal is not the bundled, sandboxed
  context that `application.sb` grants `RootDomainUserClient` to, so it would
  have proved nothing about whether the shipping app can sleep. The cost is that
  `sleep` needs the app running and exit 0 means the request was accepted, not
  that the Mac is asleep.

- Sleep now goes through `IOPMSleepSystem` rather than a `pmset` subprocess.
  The old comment claiming that call needs root was simply wrong — its header
  asks for "root **or** the console user" — and `pmset` is made of the same two
  IOKit calls, so Sleepy was spawning a process to do what it could do itself.
  `pmset` and the Apple event route stay on as fallbacks that a normal launch
  never reaches, and `sleepMethod iokit` forces the new one on its own.
- **The Mac App Store is open, with nothing given up.** The App Sandbox grants
  every app the `RootDomainUserClient` that `IOPMSleepSystem` needs, so a
  sandboxed build sleeps the Mac with no entitlement beyond the sandbox itself
  and no consent prompt. `Resources/SleepyMAS.entitlements` is down from three
  keys to one: the Apple events entitlement and the temporary exception that
  would have had to be justified at review are gone. Evidence and the remaining
  non-technical blockers are in `docs/APP_STORE.md`.
- A Wake on LAN magic packet is now classified as a network wake instead of an
  unknown one. On an Apple Silicon Mac it arrives as `Enet.MagicPacket` with no
  wake type at all, which fell through to `.unknown` and so was *watched* — a
  Mac woken remotely to be worked on could be put back to sleep two minutes
  later, before anybody had logged in for the remote-login check to see.
- Inside the sandbox the `utmpx` login database reads as empty, so a store build
  falls back to the power assertion for remote-login detection and cannot name
  the host it is protecting. The protection itself is unaffected.

- **Keep remote logins connected** (on by default). Somebody working over SSH
  touches no keyboard this Mac can see, so until now they looked exactly like
  an abandoned machine. Sleepy now checks for open remote logins and treats the
  two sleep routes differently: a click asks you to confirm, naming the hosts
  that would be cut off, while an automatic sleep after an accidental wake
  stands down silently — there being nobody at the machine to answer a dialog.
  Read from the `utmpx` login database, falling back to the power assertion
  macOS raises for a remote login when that database is out of reach, as in a
  sandboxed build. No privileges, no subprocess. Screen sharing opens no
  terminal and is not covered.
- **Sleep again after an accidental wake** (off by default). After a wake a
  keyboard or mouse could have caused, Sleepy watches for a cooldown — 2
  minutes by default, configurable. Any input at all calls it off; nothing
  touched for the whole cooldown and the Mac goes back to sleep. Wakes
  attributed to the lid, power button, power adapter, a scheduled task or the
  network are left alone, and a sleep from anywhere else simply ends the watch.
  The wake reason is read from `IOPMrootDomain` — no privileges, no subprocess.
- A second way to sleep the Mac, for builds that can't reach `pmset`: an Apple
  event to System Events, which works inside the App Sandbox at the cost of a
  consent prompt. The default `auto` tries `pmset` first and only falls through
  on failure, so an ordinary build still asks for nothing. Forced either way
  with `defaults write com.sleepy.app sleepMethod pmset|applescript|auto`, and
  `ENTITLEMENTS=Resources/SleepyMAS.entitlements make app` builds a sandboxed
  one to test against.

- Left click now **pauses** a running sequence instead of cancelling it, and a
  further click continues from exactly where it was held — the remaining grace
  period is kept, not restarted. A pause taken after the countdown has finished
  resumes back into waiting for the mouse.
- **Cancel Sleep** moved to the right-click menu, which now also mirrors the
  click as Sleep Now / Pause Sleep / Continue Sleep.
- The countdown turns red for its last 5 seconds, and stays red through the
  stillness wait. A paused sequence shows its held value dimmed in brackets.
- Time spent paused is excluded from the duration a sleep is recorded with.

## [1.0.0] — 2026-08-11

First release.

- Menu bar app (no Dock icon) that sleeps the Mac only after the mouse has
  genuinely stopped moving: a 5-second grace period, then 2 seconds of
  stillness, with any movement restarting the full stillness window.
- Left click arms or cancels; right click opens the menu.
- Sleep history: every sleep is logged with its total duration, how much of it
  was spent waiting for the mouse to settle, and how many times a movement
  restarted the stillness window. The menu shows the last sleep, the last five,
  and a summary for the current day.
- Configurable countdown and stillness windows, and launch at login.
- Requires no system permissions — no Accessibility, Input Monitoring,
  Automation, or network access.
- Universal binary (Apple Silicon + Intel), macOS 13 or later.
