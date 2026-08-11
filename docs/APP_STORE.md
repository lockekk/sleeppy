# Can Sleepy be sold on the Mac App Store?

**Yes, and at no cost to how it works.** The sandbox question that
`docs/VERIFYING.md` was written to answer is settled: Sleepy sleeps the Mac from
inside the App Sandbox using one public IOKit call, needing no entitlement
beyond the sandbox itself, no consent prompt, and no subprocess.

This document is the evidence, so that nobody has to take the conclusion on
trust or rediscover it later. Measured on 2026-08-12, on an Apple Silicon Mac
running macOS 15.

---

## The premise that was wrong

Every version of this repo up to now said the same thing, in the README, in the
`PMSetSleeper` doc comment, and in the reasoning behind shipping `pmset` at all:

> `IOPMSleepSystem` needs root.

It does not. From the public SDK header,
`IOKit.framework/Headers/pwr_mgt/IOPMLib.h`:

```c
/*! @function IOPMSleepSystem
    @abstract Request that the system initiate sleep.
    @discussion For security purposes, caller must be root or the console user.
    @param fb  Port used to communicate to the kernel, from IOPMFindPowerManagement.
    @result Returns kIOReturnSuccess or an error condition if request failed.
 */
IOReturn IOPMSleepSystem ( io_connect_t fb ) AVAILABLE_MAC_OS_X_VERSION_10_0_AND_LATER;
```

Root **or the console user** — and a menu bar app the user launched is the
console user. The function is public, declared in a public header, and carries
no deprecation attribute.

`pmset` settles any remaining doubt. It is the tool this app has been shelling
out to, and it is made of the same two calls:

```console
$ nm -u /usr/bin/pmset | grep -iE "IOPM(Sleep|FindPower)"
_IOPMFindPowerManagement
_IOPMSleepSystem
```

Its own entitlements are for display control, the SMC, battery data and power
logging — nothing that grants sleep. `pmset sleepnow` works for an ordinary user
because `IOPMSleepSystem` works for an ordinary user. Sleepy was launching a
process to make a call it could have made itself.

## The sandbox allows it, in writing

`/System/Library/Sandbox/Profiles/appsandbox-common.sb:664` defines:

```scheme
(define (power-assertions)
  (allow mach-lookup
         (global-name
           "com.apple.PowerManagement.control"
           "com.apple.iokit.powerdxpc"))
  (allow iokit-open-service (iokit-registry-entry-class "IOPMrootDomain"))
  (allow iokit-open-user-client
         (iokit-user-client-class "RootDomainUserClient")))
```

`RootDomainUserClient` is the user client `IOPMSleepSystem` is called on, and
`IOPMrootDomain` is the registry entry the wake reason is read from.

`/System/Library/Sandbox/Profiles/application.sb:736` invokes it:

```scheme
(power-assertions)
```

Bare, at the top level. Not inside a `(when (entitlement …))`, not behind a
temporary exception. **Every sandboxed macOS app has this.** There is nothing to
request, nothing to justify at review, and nothing that can be revoked in
Privacy & Security afterwards.

## Measured, not just read

`docs/VERIFYING.md` §4b asks for the sandbox to be tested by sleeping a
sandboxed build. That is not a test this repo is allowed to run — somebody uses
this machine, possibly over SSH. So it was run as a read-only probe instead: a
bundle signed with `Resources/SleepyMAS.entitlements`, which opens the power
management connection and closes it again, and never calls `IOPMSleepSystem`.
The same binary was run unsandboxed for a baseline.

| Capability | Unsandboxed | Sandboxed | Used by |
|---|---|---|---|
| `IOPMFindPowerManagement` — opens `RootDomainUserClient` | pass | **pass** | `PowerManagementSleeper` |
| `exec /usr/bin/pmset -g` | pass | **pass** | `PMSetSleeper` |
| `getutxent` — the login database | pass, 8 entries, 1 remote | **fail, 0 entries** | `SystemRemoteSessionMonitor` |
| `IOPMCopyAssertionsByProcess` | pass, `ttyassertion` found | **pass, `ttyassertion` found** | `SystemRemoteSessionMonitor` fallback |
| `CGEventSource.secondsSinceLastEventType` | pass | **pass** | the stillness wait, the wake watch |
| `IOPMrootDomain` Wake Type / Wake Reason | pass | **pass** | `WakeReason` |

Two results worth dwelling on.

**The sleep route opens.** This is the whole question, and it is a pass. What the
probe deliberately did not do is send the sleep command, so the last link is
argued rather than observed: the kernel's check is `kIOClientPrivilegeLocalUser
|| kIOClientPrivilegeAdministrator` against the calling task's audit token, which
sandboxing does not alter, and the profile allows the user client with no
per-method filter. `pmset`, holding no relevant entitlement, demonstrates the
console-user path on this hardware. §4b of `docs/VERIFYING.md` is the human step
that closes it.

**`pmset` was reachable too**, which was not expected — the sandbox does not
block exec'ing it. That makes the old fallback design workable but pointless:
the direct call is better on every axis, and a sandboxed GUI app spawning a
system binary is a thing App Review can take an interest in for its own reasons.

## The one thing the sandbox does cost

`getutxent` returns **zero entries** inside the sandbox — not "no remote
sessions", but no readable database at all. `SystemRemoteSessionMonitor` loses
its primary source, and with it the hostnames.

The fallback that was already written for exactly this holds.
`IOPMCopyAssertionsByProcess` works sandboxed and found the live
`com.apple.powermanagement.ttyassertion` during the probe, with a real SSH
session open at the time. So **Keep remote logins connected** still works in a
store build; it degrades to knowing that somebody is out there without being
able to say who, which is what `RemoteSession(host: "")` already represents.

What this changes is wording, not safety: the confirmation alert cannot name an
address in a sandboxed build. Worth checking that it reads sensibly with nothing
to name — `docs/VERIFYING.md` §3f expects "an alert naming the address you
connected from", and a store build will not have one.

## What changed in the code

- `PowerManagementSleeper` (`Sources/SleepyCore/SystemSleeper.swift`) —
  `IOPMFindPowerManagement` then `IOPMSleepSystem`, off the main thread.
- `SleepMethod.auto` now chains three rungs: IOKit, then `pmset`, then Apple
  events, ordered by what each costs when it works — nothing, a subprocess, a
  revocable consent prompt. A normal launch stops at the first.
- `SleepMethod.powerManagement` (`iokit`) forces the new route on its own, for
  proving the fallbacks are not quietly doing the work.
- `Resources/SleepyMAS.entitlements` is down to `com.apple.security.app-sandbox`.
  The Apple events entitlement and the temporary exception are gone.

`AppleScriptSleeper` is kept as the last rung. It costs nothing while it is not
reached, and "both IOKit routes failed" is a state worth having an answer for.

For a store build, `NSAppleEventsUsageDescription` can also come out of
`Info.plist` — it exists only for the Apple event route.

---

## What still stands between this and the store

The sandbox is answered. These are not, and the first one is not a technical
problem.

**The seller name.** An individual Apple Developer account publishes under the
member's legal name, shown on the product page. This project is published as
`lockekk`. The only way to show a name that is not your own is an organization
account, which needs a legal entity and a D-U-N-S number. Worth deciding before
paying for anything.

**Guideline 4.2, minimum functionality.** A small utility that substitutes for
one item in the Apple menu is the shape of app this guideline is aimed at. The
argument against it is feature depth that Apple's own sleep does not have —
pause and resume with the remaining time carried, the sleep history, the
accidental-wake watch, the remote-login protection. Lead with those in the
review notes rather than with "it sleeps the Mac".

**Build mechanics.** `scripts/build_app.sh` ad-hoc signs and
`scripts/deploy_macos.sh` produces a Developer ID DMG. Neither produces a store
build: that needs an App Store Connect record, an Apple Distribution
certificate, an `embedded.provisionprofile` inside the bundle, and upload via
Transporter rather than `notarytool`. None of it is hard; none of it exists yet.

**Housekeeping.** `Info.plist` still reads `Copyright © 2026 someone.`

## Reproducing this

The sandbox profile is readable on any Mac:

```bash
grep -n -A6 "define (power-assertions)" /System/Library/Sandbox/Profiles/appsandbox-common.sb
grep -n "power-assertions" /System/Library/Sandbox/Profiles/application.sb
grep -n -B6 "IOPMSleepSystem" "$(xcrun --show-sdk-path)/System/Library/Frameworks/IOKit.framework/Headers/pwr_mgt/IOPMLib.h"
nm -u /usr/bin/pmset | grep -iE "IOPM(Sleep|FindPower)"
```

The probe itself was a throwaway, per the standing rule in `CLAUDE.md` that a
permanent test depending on machine state is a flaky test. To rebuild one: sign
a bundle with `Resources/SleepyMAS.entitlements`, call
`IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))`, check the result is
non-zero, and `IOServiceClose` it. Do not call `IOPMSleepSystem` from a probe.
