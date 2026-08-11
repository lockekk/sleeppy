# Working on Sleepy

## Build and test

```bash
swift test          # the whole suite — fast, no GUI, nothing sleeps
make app            # build/Sleepy.app: universal, ad-hoc signed, runnable
./run_task.sh       # menu for everything else: sandboxed builds, DMG, state
```

`./run_task.sh <task>` exits with that task's own status, so it chains with
`&&` and can be called from CI. The bare form opens the menu instead.

## Layout

Two targets, split so the interesting part can be tested without a running
`NSApplication`:

- **`SleepyCore`** — the state machine and the system interfaces it talks to.
  No AppKit. Everything takes its clock and its system readings by injection,
  so tests drive whole sequences on a fake clock in microseconds.
- **`Sleepy`** — the AppKit shell: status item, preferences window, alerts.

Anything with a decision worth testing belongs in `SleepyCore` behind a
protocol. `WakeReasonReading`, `InputActivityMonitoring`,
`RemoteSessionDetecting` and `SystemSleeping` all exist for that reason, and
each has a fake in the tests rather than a live system call.

## Verifying

**Never verify by actually sleeping the Mac, and never synthesize clicks or key
events to drive the GUI.** Somebody is using this machine. They may be on it
over SSH, in which case a sleep disconnects them mid-command — the exact
failure this app now goes out of its way to prevent.

What to do instead:

- Test the decision on a fake clock. A real sleeper is never constructed in
  tests; `SleepDriverTests` injects one that records instead of sleeping.
- To check a reader against live machine state, a throwaway test that calls the
  real reader and prints what it found is fine — then delete it. A permanent
  test that depends on machine state is a flaky test.
- The behaviour that genuinely needs a Mac and a human is written down in
  `docs/VERIFYING.md`. Add to that document rather than improvising a check.
- To find out whether a system reading survives the App Sandbox, sign a throwaway
  bundle with `Resources/SleepyMAS.entitlements` and have it *read* and print.
  Never have a probe call `IOPMSleepSystem` or run `pmset sleepnow`.
  `docs/APP_STORE.md` records what that method has already established.

Read-only inspection is always fine: `pmset -g`, `pmset -g assertions`, `who`,
`ioreg`, `codesign -d`. Note that `pmset -g` is harmless and `pmset sleepnow`
is not.

## Commits

Sentence-case subject saying what changed, then prose explaining why: what was
wrong, what it cost, and what the fix gives up. Recent history is the register
to match. No conventional-commit prefixes.

Commit to `main` and push in the same step — no feature branch. Force-pushes,
history rewrites, tags and releases are the exceptions, and get asked about
first.

Every commit ends with:

```
Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>
```

## Known gaps

- Screen sharing is invisible to both the remote-login check and the input
  monitor, so a screen-sharing session can still be slept on.
- No sleep has been observed on real hardware by any route, including the one
  that ships. What is proven is that its connection opens on both sides of the
  sandbox.
- `utmpx` reads as empty inside the sandbox, so a Mac App Store build detects
  remote logins through the power assertion alone and cannot name the host.
- The wake-reason and remote-login strings macOS exposes are undocumented and
  vary by hardware and OS version. They are matched loosely on purpose, and
  anything unrecognised errs toward *not* sleeping.
