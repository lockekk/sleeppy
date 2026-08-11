# Changelog

## [Unreleased]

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
