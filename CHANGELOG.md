# Changelog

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
