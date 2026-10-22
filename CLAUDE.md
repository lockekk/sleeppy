# Working on Sleeppy

## Build and test

```bash
swift test          # the whole suite — fast, no GUI, nothing sleeps
make app            # build/Sleeppy.app: universal, ad-hoc signed, runnable
./run_task.sh       # menu for everything else: sandboxed builds, DMG, state
```

`./run_task.sh <task>` exits with that task's own status, so it chains with
`&&` and can be called from CI. The bare form opens the menu instead.

`BUILD.md` is the long form of everything below — the command line, the sleep
routes, the sandboxed build, releasing. `README.md` is the product only, and
carries nothing a developer needs.

## Layout

Two targets, split so the interesting part can be tested without a running
`NSApplication`:

- **`SleeppyCore`** — the state machine and the system interfaces it talks to.
  No AppKit. Everything takes its clock and its system readings by injection,
  so tests drive whole sequences on a fake clock in microseconds.
- **`Sleeppy`** — the AppKit shell: status item, preferences window, alerts.

Anything with a decision worth testing belongs in `SleeppyCore` behind a
protocol. `WakeReasonReading`, `InputActivityMonitoring`,
`RemoteSessionDetecting` and `SystemSleeping` all exist for that reason, and
each has a fake in the tests rather than a live system call.

The command line follows the same split: `CommandLineOptions.swift` and
`CommandLineReports.swift` are pure — argv in, values out, no IO — and
`Sources/Sleeppy/CommandLineRunner.swift` is the part that reads the machine and
prints. A `sleep` is handed to the running app over the `sleeppy://` URL scheme
rather than performed in the CLI process, so there is one countdown rather than
two racing and the sleep happens inside the signed bundle, which is the only
place the sandbox grant behind `IOPMSleepSystem` applies.

## Verifying

**Never verify by actually sleeping the Mac, and never synthesize clicks or key
events to drive the GUI.** Somebody is using this machine. They may be on it
over SSH, in which case a sleep disconnects them mid-command — the exact
failure this app now goes out of its way to prevent.

What to do instead:

- Test the decision on a fake clock. A real sleeper is never constructed in
  tests; `SleepDriverTests` injects one that records instead of sleeping.
- To check a reader against live machine state, run the CLI:

  ```bash
  build/Sleeppy.app/Contents/MacOS/Sleeppy probe --json
  build/Sleeppy.app/Contents/MacOS/Sleeppy sleep --dry-run --countdown 2 --quiet 1
  ```

  `probe` and `status` only read. `--dry-run` runs both stages against the real
  clock and the real mouse and swaps out only the last step, so it exercises the
  whole sequence and sleeps nothing. These are the agent-safe surface; prefer
  them to a throwaway test.
- **`Sleeppy sleep` without `--dry-run` really sleeps the Mac.** Never run it,
  and never suggest it to verify a change. It refuses while somebody is logged
  in remotely, but do not lean on that — check `probe` first and leave the live
  path to a human.
- Behaviour that genuinely needs a Mac and a human — a real sleep, a real wake,
  launch at login across a reboot — is left to a human. Say what needs checking
  and how, rather than improvising a check.
- To find out whether a system reading survives the App Sandbox, sign a throwaway
  bundle with `Resources/SleeppyMAS.entitlements` and have it *read* and print.
  Never have a probe call `IOPMSleepSystem` or run `pmset sleepnow`. That
  method has already shown the power-management connection, `CGEventSource`,
  the wake reason and the power assertions all survive, and `utmpx` does not.

Read-only inspection is always fine: `pmset -g`, `pmset -g assertions`, `who`,
`ioreg`, `codesign -d`. Note that `pmset -g` is harmless and `pmset sleepnow`
is not.

## Commits

Sentence-case subject saying what changed, then prose explaining why: what was
wrong, what it cost, and what the fix gives up. Recent history is the register
to match. No conventional-commit prefixes.

**Only commit when asked to.** Finishing a change is not permission to commit
it — leave the work in the tree, say what is uncommitted, and wait. Approval of
the work itself is not approval to commit.

**Commit only; never push.** When told to commit, commit and stop there.
Pushing is a separate instruction, and so are force-pushes, history rewrites,
tags and releases.

**Commit to whatever branch is checked out.** Branching is theirs: never create
a branch, never switch to one, and never assume `main` is where the work goes.
Read the current branch and commit there. If it looks like the wrong branch for
the change, say so and let them move it.

Every commit ends with:

```
Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>
```

## Known gaps

- Screen sharing is invisible to both the remote-login check and the input
  monitor. The automatic path no longer sleeps on one, because the screen
  sharing subsystem holds a sleep assertion and `SleepAssertionReading` now
  stands the watch down for those — but a **clicked** sleep still cuts the
  session off without an alert, since nothing names who is out there.
- `utmpx` reads as empty inside the sandbox, so a Mac App Store build detects
  remote logins through the power assertion alone and cannot name the host.
- The wake-reason and remote-login strings macOS exposes are undocumented and
  vary by hardware and OS version. They are matched loosely on purpose, and
  anything unrecognised errs toward *not* sleeping.
