# Shipping Sleeppy to the Mac App Store

A pre-submission soak of the whole repository, written on **2026-08-12** against
commit `ff4b679` and brought forward on **2026-08-14** to `0870038`, for the
stated target: **a paid app, one dollar, every storefront**.

`docs/APP_STORE.md` answered one question — *can a sandboxed build sleep the
Mac?* — and answered it well. This document is the rest of the questions. It is
deliberately blunt about the things that are not code, because those are the
ones that cost weeks rather than hours.

Read the verdict, then the blockers, then work the checklist at the end.

---

## Verdict

**The build pipeline is ready. The product decisions are not.**

`scripts/build_mas.sh` produces a package that is correctly signed, correctly
entitled, universal, and carries a valid profile — I verified the artifact in
`outputs/`, not just the script. If the only question were "does the package
upload", the answer would be yes.

What stands between here and a live paid app:

| | Count | Where |
|---|---|---|
| **Blockers** — decide before spending money | 3 | [§2](#2-blockers) |
| **Rejection risks** — likely to cost a review round | 5 | [§3](#3-rejection-risks) |
| **Product risks** — the one-star kind, after approval | 4 | [§4](#4-product-risks) |
| **Code findings** — worth fixing while you are in here | 4 | [§5](#5-code-findings) |

One of the blockers (§2.1) is genuinely irreversible once the app is published,
and it collides directly with the pseudonymity this project has been built
around. Settle it first.

---

## 1. What was verified

Recorded so nobody repeats it. Everything here is read-only — nothing was slept,
no GUI was driven, no event was synthesized.

Every package row below describes the artifact built at `ff4b679` on
2026-08-12, which is what still sits in `outputs/`. Two commits have landed
since, so that package is **not** a build of HEAD; §6.2's rebuild-and-re-verify
step is what closes the gap, and none of these rows should be read as current
until it has been run.

| Check | Result |
|---|---|
| `swift test` | **186 tests, 0 failures**, 0.05s — re-run at `0870038` |
| `outputs/Sleeppy_1.0.0_macos_universal.pkg` — architectures | **x86_64 + arm64** universal |
| — signature | `Authority=Apple Distribution`, timestamped, flags `0x0` |
| — entitlements | `app-sandbox`, `application-identifier`, `team-identifier`, and nothing else |
| — `embedded.provisionprofile` | present, App ID matches, expires **2027-05-10** |
| — installer signature | `3rd Party Mac Developer Installer`, chain to Apple Root CA |
| — `LSApplicationCategoryType` | `public.app-category.utilities`, added by the build |
| — `NSAppleEventsUsageDescription` | correctly stripped |
| `Resources/AppIcon.icns` | all ten sizes, 16 through **1024** — meets the store minimum |
| `Sleeppy probe --json` | reads cleanly on this machine |
| `Sleeppy status` | reads cleanly; an instance is running |
| Repo hygiene | no TODO/FIXME anywhere, no tracked secrets, `.gitignore` covers profiles and certs |
| Working tree | clean at `0870038` |

Two things the artifact check turned up that the scripts do not mention, both in
§3 and §5 below: the store binary still contains the AppleScript route, and
`CFBundleVersion` is derived in a way that will eventually go backwards.

---

## 2. Blockers

### 2.1 Your legal name will be published — twice over

`docs/APP_STORE.md` already flags half of this. The other half is worse.

**The seller name.** An individual Apple Developer account sells under the
member's legal name. It appears on the product page, on the receipt, and in
search. There is no pseudonym field. `MEMORY`/`CLAUDE.md` and the whole shape of
this repo — `build_mas.sh` reading the team ID off the certificate specifically
so no legal name lands in the tree — say this project is published as `lockekk`.
Submitting from an individual account throws that away permanently.

**The EU trader requirement, which is the part that bites.** Apple requires
anyone distributing in the EU to declare trader status under the Digital
Services Act. Selling an app for money makes you a trader. A verified trader's
**name, address, phone number and email are shown publicly on the product page**
in EU storefronts. Not just a name — an address.

So "one dollar, all regions" as stated means publishing a home address unless
something changes.

| Option | Cost | What the store shows |
|---|---|---|
| **Individual account, all regions** | nothing | legal name everywhere, plus full contact details in the EU |
| **Organization account** (recommended if the pseudonym matters) | a legal entity + a D-U-N-S number; days to weeks, some money | the company name; EU trader details are the company's registered address |
| **Individual account, EU storefronts excluded** | nothing | legal name everywhere; loses 27 countries; does *not* buy back the seller name |
| **Give up the pseudonym** | nothing | your name, deliberately |

A registered company (an NZ Ltd, an LLC, whatever fits) with a registered
service address is the only route that keeps a public-facing name that is not
yours. Note that Apple will still want banking and tax details in a real
identity — that part is private between you and Apple, and is not the problem.

**Decide this before paying for anything.** The account type cannot be swapped
later without re-creating the listing, and a published seller name cannot be
retracted from the internet.

### 2.2 There is no public support URL or privacy policy

App Store Connect requires a **support URL** and a **privacy policy URL**, both
of which must resolve and be relevant. Right now:

- The repository is private, and `README.md` points at
  `github.com/lockekk/sleeppy/releases`, which the public cannot open.
- No privacy policy exists anywhere in the tree.

The privacy policy itself is trivial to write and unusually honest for once —
the app has no network entitlement, collects nothing, and stores a JSON blob of
sleep durations in its own container. But it has to be **hosted at a stable
public URL**. GitHub Pages off a small public repo is enough; so is any static
host. In the EU-trader case this same page is the natural home for the trader
details.

Also decide, on that page, whether the free notarized DMG stays available.
Offering the identical app free on GitHub and for a dollar on the App Store is
allowed, and it makes the dollar pointless.

### 2.3 The paid-app paperwork is not started

None of this is code, all of it gates the *price*, and some of it takes days:

- **Paid Applications Agreement** accepted in App Store Connect ▸ Business.
- **Banking** — an account in the seller's legal name (or the company's).
- **Tax forms** — US W-8BEN (individual) or W-8BEN-E (entity) for a non-US
  seller, plus whatever your own jurisdiction needs. Some storefronts require
  extra tax information before the app can be sold there at all.

Until the agreement is active the app can only be published free. An app
submitted as free and later switched to paid is fine mechanically, but you will
have shipped a free version that people keep.

---

## 3. Rejection risks

Ordered by how much a round trip costs.

### 3.1 Guideline 4.2 — minimum functionality *(possible, expensive)*

**What happens:** a reviewer sees a utility that replaces one item in the Apple
menu and rejects it as not offering enough to justify a listing. This is the
guideline written for exactly this shape of app, and paid status raises the bar
rather than lowering it.

**Solutions, in the order I would apply them:**

1. **Lead the review notes with depth, not with sleep.** The differentiators are
   real and none of them exist in macOS: pause and resume carrying the remaining
   time, the settling wait that solves the wakes-straight-back-up problem, the
   accidental-wake watch, the remote-session protection, the sleep history with
   per-sleep settling and restart counts. `0870038` added four more, all of them
   the kind of detail that reads as a considered app rather than a menu item:
   the wake watch counts its whole cooldown down in the menu bar as a dimmed
   `m:ss`, visibly distinct from the red countdown of a sleep somebody asked
   for; the settling wait draws a single braille cell filling upward, which
   pulses while input keeps arriving so a hand resting on the mouse can see the
   app is working rather than stuck; double-click to sleep, opt-in, for anyone a
   stray click has cost a sleep; and ⌘S / ⌘P / ⌘C live while the menu is open.
   Write those first. Never open with "puts your Mac to sleep".
2. **Make the screenshots carry it.** Show the open menu with real history rows
   and the Preferences window — not a bare menu bar with a moon in it.
3. **Have the depth argument ready as an appeal.** If it is rejected on 4.2, the
   Resolution Center reply that works is a feature-by-feature comparison against
   Apple menu ▸ Sleep, not a restatement of the pitch.

### 3.2 Guideline 2.1 — "we were unable to locate your app" *(likely, cheap to prevent)*

**What happens:** `LSUIElement` is true. The reviewer installs, double-clicks,
and *nothing happens* — no window, no Dock icon, no first-run anything. A moon
appears in a menu bar that on a review machine is already crowded. This is one
of the most common macOS rejections there is, and it is entirely self-inflicted.

`0870038` widened the status item to 40pt and made the tooltip correct from the
first render, which helps a reviewer who has already found the moon and does
nothing for one who has not. The finding stands unchanged: first launch is still
a bare icon and no words.

**Solutions:**

1. **Add a first-run window.** One panel on first launch: "Sleeppy lives in your
   menu bar — click the moon to sleep", with an arrow or a picture of the icon,
   and a Done button that never shows again. This is worth doing for real users
   regardless of review; a paid app that appears to do nothing on first launch is
   also a refund request. *Recommended — a couple of hours, and it retires this
   risk and improves the product.*
2. **Spell it out in the review notes** ("this is a menu bar app; after
   launching, look for the moon icon in the right-hand side of the menu bar").
   Do this in addition, not instead.

### 3.3 The reviewer clicks it and their Mac goes to sleep *(likely, harmless if expected)*

There is no way around this — sleeping is the function. But a machine that goes
dark five seconds after a click reads as a crash to someone who did not expect
it, and a reviewer who has to log back in is not in a generous mood.

**Solution:** say it in the review notes, plainly and first:

> Clicking the menu bar icon starts a five-second countdown and then puts the Mac
> to sleep. This is the app's purpose. Click the icon again during the countdown
> to pause it, or right-click ▸ Cancel Sleep to stop it entirely. Wake the Mac
> normally afterwards.

### 3.4 The AppleScript route is still in the store binary *(possible, cheap to prevent)*

I found this in the packaged app, not in the source:

```
$ strings Sleeppy.app/Contents/MacOS/Sleeppy | grep "System Events"
tell application "System Events" to sleep
NSAppleScriptErrorNumber
```

The store build ships `AppleScriptSleeper` — the compiled string, the
`NSAppleScript` symbols, the error handling — while `build_mas.sh` deliberately
strips `NSAppleEventsUsageDescription` from `Info.plist`. That combination is
"binary sends Apple events, bundle declares no reason to", which is precisely
the shape automated review checks look for. The route is also unreachable in a
sandboxed build by design, so nothing is lost by removing it.

**Solutions:**

1. **Compile it out of the store build** — a `SLEEPPY_STORE` compilation
   condition that drops `AppleScriptSleeper` (and, per §3.5, `PMSetSleeper`) and
   makes `SleepMethod.auto` return a bare `PowerManagementSleeper`. The direct
   Developer ID build keeps all three rungs. *Recommended.*
2. Put `NSAppleEventsUsageDescription` back in the store build. Cheaper, but it
   promises a prompt that a sandboxed build can never show, which is a question
   at review with no good answer — `build_mas.sh` already says so.
3. Ship as-is and be ready to fix it if the upload is refused. The failure is
   fast and clearly worded, so this is survivable; it just costs a round trip.

### 3.5 A sandboxed GUI app spawning `/usr/bin/pmset` *(possible, same fix)*

`docs/APP_STORE.md` calls this out already — "a thing App Review can take an
interest in for its own reasons" — and then ships it anyway. Its own analysis
shows the rung is worthless under the sandbox: `pmset` makes the identical two
IOKit calls from a child that inherits the same sandbox and the same console-user
status, so if the direct call fails, `pmset` fails for the same reason.

**Solution:** the same compilation condition as §3.4. A store build with exactly
one sleep route is easier to defend, easier to explain, and provably identical in
behaviour.

---

## 4. Product risks

These do not block approval. They are the ones that produce one-star reviews
from strangers, which for a paid app is worse.

### 4.1 The wake watch ignores every other app's power assertion *(fixed 2026-08-14)*

**Fixed.** `SleepAssertionReading` is a reader in `SleeppyCore` like every
other, `WakeWatcher` stands down for anything holding `PreventUserIdleSystemSleep`
or `PreventSystemSleep`, and `probe` reports what it sees under `machine busy:`.
The rest of this section is kept as written, because the reasoning is what the
tests now pin down — and because of one thing the fix turned up that anyone
touching it needs to know, recorded at the end.

`WakeWatcher` stands down for hardware input and for remote logins. It does not
look at power assertions at all — I grepped; the only assertion code in the tree
is `RemoteSessionMonitor` looking for `ttyassertion`.

**What that means in practice:** somebody nudges the keyboard, macOS starts the
work it always starts on a wake — a Time Machine backup, an iCloud catch-up, a
resumed download — nobody touches the machine for 60 seconds, and Sleeppy sleeps
it on top of a running backup. Same for a long export or a `brew upgrade` left
running. Every one of those holds `PreventUserIdleSystemSleep` or
`PreventSystemSleep` — the system knows, and Sleeppy does not ask.

This is stated more narrowly than when it was written, because the watch itself
narrowed: only `.hid` is watched now, so the "the Mac wakes at 3am for something
the classifier can't read" version of this no longer happens. What remains is a
genuine keyboard wake, which is the case the feature exists for, and it is
enough — the backup starts *because* of the wake being watched.

This is only a problem on the automatic path. A user who clicks the icon means
it, and should keep overriding everything.

**It became a good deal more reachable on 2026-08-13.** When this section was
written, `classify()` read any wake type containing "user" as intent, and this
Mac types a keyboard wake as `UserActivity Assertion` — so the commonest
accidental wake there is was being filed as deliberate and no watch ever
started. `1164dd5` fixed that, correctly. The consequence for this section is
that the scenario above went from something the classifier was quietly
suppressing to something the feature now does on purpose. The fix did not create
the gap, it exposed it. Treat the priority here as raised rather than merely
restated.

Restricting the watch to `.hid` (2026-08-14) does not close it and was never
meant to. It removes the wakes this could not read; the keyboard wake it was
always aimed at is exactly the one that collides with an assertion.

**Solutions:**

1. **Check assertions in `WakeWatcher` before requesting sleep** — the machinery
   is already there. It is verified sandbox-safe already
   (`IOPMCopyAssertionsByProcess` works in the store build, per APP_STORE.md), it
   goes behind a protocol in `SleeppyCore` like every other reader, and it tests
   on a fake. *Done, as `SleepAssertionMonitor.swift`.*
2. Ship the feature off by default and warn in its Preferences label. It already
   defaults to off, which is why this is a risk rather than a blocker.
3. Document the gap in the App Store description. Weakest option; people do not
   read descriptions before leaving reviews.

**What the fix turned up, and why it is not the aggregate count.** This section
originally proposed `IOPMCopyAssertionsStatus` and its system-wide totals. That
would have been wrong, and quietly so: `PreventUserIdleSystemSleep` reads **1 on
an idle Mac with its screen on**, held by `powerd` itself and named *"Powerd -
Prevent sleep while display is on"*. The display is on after every wake, so the
aggregate form would have stood down every time and the feature would never have
fired again — with nothing to say why. The shipped version enumerates by
process, drops assertions owned by `powerd`, and treats what is left as work.

That exclusion is one undocumented owner name doing load-bearing work, in a file
whose comments explain it. Also seen on this Mac during development: `sharingd`
holding `PreventUserIdleSystemSleep` named `Handoff`, transiently. It is real
work, so standing down for it is correct, but a Mac where Handoff sat on
permanently would see this feature rarely fire. `probe` prints the live list —
`machine busy:` — which is how that gets diagnosed instead of guessed at.

**Corrected 2026-08-15: both halves of that paragraph were wrong.** `Handoff` is
not real work — it is Continuity advertising itself, and a sleep interrupts
nothing. And it does not need to "sit on permanently" to break things: 135 holds
in this Mac's log, 116 of them longer than two minutes, median 2m12s, longest
14m57s. Any cooldown short enough to be useful expires inside one, so whenever a
hold happened to be up at an `.hid` wake, the watch stood down about two seconds
in and that wake went unslept. Two wakes on 2026-08-15 went that way, the first
leaving the Mac awake 21 minutes until macOS's own idle timer got to it.
`sharingd`/`Handoff` now joins `powerd` and `WindowServer` as bookkeeping —
excused by assertion *name*, since the same process runs AirDrop and a transfer
in flight is genuinely work.

**It is intermittent, and that is the interesting part.** Handoff coincided with
only 3 of the last 22 full wakes, with no relation to how long the Mac had slept
— 13- and 14-minute sleeps produced none. Most of the 135 holds land during
ordinary use, presumably when a Continuity device is nearby. So the feature
worked most of the time and failed completely for minutes whenever the two
lined up, which is why it was reported as working "not very well" rather than
being broken. A first guess that this fired at every wake was wrong and is worth
recording as wrong: the frequency was assumed from two observed cases before the
other twenty were counted.

The lesson worth keeping is the diagnostic one. `probe` does print the live
list, and it never showed this, because the assertion is gone within a few
minutes and nobody runs `probe` inside the window where it matters. What found
it was `pmset -g log`, which timestamps assertions taken and released and can be
read *after* the fact. A transient that only exists during the cooldown is
invisible to a tool you run afterwards.

### 4.2 Screen-sharing sessions still get slept on *(mostly closed 2026-08-14)*

`CLAUDE.md` lists it under Known gaps: screen sharing is invisible to both the
remote-login check and the input monitor, because `.hidSystemState` deliberately
ignores software-warped cursors. On your own Mac that is a footnote. Sold to
strangers, someone screen-sharing into their home Mac loses the session and
blames the app.

Two changes on 2026-08-14 took most of this away, neither of them aimed at it:

- **Only `.hid` wakes are watched.** Connecting to a sleeping Mac wakes it over
  the network, which is not watched at all now — so the commonest version of
  this, where the connection itself is what wakes the machine, cannot happen.
- **The assertion check.** Screen sharing holds a sleep assertion, so the
  automatic path stands down for a live session exactly as it does for a backup.
  This is solution 1 below, arrived at sideways.

**What is left,** and it needs saying plainly: a **clicked** sleep still cuts a
screen-sharing session off, with no alert, because nothing here can name who is
on the other end. That is the same behaviour as sleeping from the Apple menu,
and unlike the SSH case there is no warning dialog. Worth one line in the App
Store description under a "not for" heading (solution 2), which costs nothing
and is honest.

**Solutions:**

1. Treat a live screen-sharing session as a remote session — the screen sharing
   subsystem holds its own assertion, so the fix rides along with §4.1's
   assertion reader. *Done, by way of §4.1.*
2. State it in the App Store description under a "not for" line. Honest, cheap,
   and lowers the refund rate. **Still worth doing, for the clicked path.**
3. Leave it. Defensible only because the automatic path is off by default.

### 4.3 Launch at login is verified nowhere *(code fixed 2026-08-14; the reboot is still yours)*

**Half closed.** The decision moved into `LoginItemPolicy` in `SleeppyCore` and
is tested across all four `SMAppService` states; the misleading error text is
gone; and `docs/VERIFYING.md` §3g is the by-hand walkthrough, reboot included.
What has still never happened is somebody running it.

The fix turned up a third thing this section did not know about, worse than
either of the two it did: **`register()` does not throw when the login item
needs approval.** It returns cleanly, the status stays `requiresApproval`, and
the old `isEnabled` — which asked only whether the status was `enabled` — read
that as off and put the checkbox back. So a user could tick the box, watch it
untick itself, and be told nothing at all. That is now the ticked state plus a
sheet with a button into System Settings.


`LoginItem` uses `SMAppService.mainApp`. There is no test for it — it lives in
the AppKit target — and `docs/VERIFYING.md` has **no section covering it at
all**; I grepped both it and `BUILD.md`. So the one preference that persists
across reboots has never been checked in a sandboxed, store-installed
configuration.

Worse, its failure message is wrong in that configuration: it tells the user the
app "is running from an unsigned build or from somewhere other than the
Applications folder", which will be false for every store install.

**Solutions:**

1. Add a `docs/VERIFYING.md` section: install a sandboxed build into
   `/Applications`, tick the box, confirm it appears in System Settings ▸ General
   ▸ Login Items, reboot, confirm the moon comes back, untick, confirm it goes.
   *Do this before submitting — it is fifteen minutes.*
2. Soften the error text so it does not assert a cause it cannot know.

### 4.4 The remote-session alert cannot name anyone in a store build

Already documented in `docs/APP_STORE.md`: `getutxent` returns zero entries under
the sandbox, so the alert degrades to "Sleeping now will disconnect them."
`RemoteSession(host: "")` handles it and `disconnectionWarning` reads correctly
with nothing to name — I checked the code path, it is sound.

What is *not* updated is `docs/VERIFYING.md` §3f, which still expects "an alert
naming the address you connected from". Fix the expectation so the next person
does not read a correct store build as broken.

---

## 5. Code findings

### 5.1 Any local process can sleep the Mac through the URL scheme

`sleeppy://sleep?countdown=0&quiet=0.5` arms a sleep about half a second long.
`Preferences.countdownRange` starts at **0**, so the clamp in
`AppDelegate.config(countdown:quiet:)` — which exists precisely to guard the URL
against "a hand-typed countdown of a million seconds" — permits the dangerous
direction. `yes=1` additionally skips the remote-session confirmation, and
LaunchServices will *launch* Sleeppy to deliver the URL if it is not running.

Browsers prompt before handing off to a custom scheme, so this is not a
one-click web attack. Any other local process, script, or `open sleeppy://…`
has no such gate.

Severity is annoyance rather than data loss — but for a paid app facing
strangers, and as something a reviewer might poke at, it is worth closing.

**Solutions:**

1. **Strip `CFBundleURLTypes` from the store build**, the same way
   `NSAppleEventsUsageDescription` is stripped. The URL scheme exists to serve
   the command line, which is a developer feature; store users have no workflow
   that reaches it. One `PlistBuddy -c Delete` line in `build_mas.sh`, and the
   whole surface is gone. *Recommended.*
2. Give URL-originated requests their own floor — a minimum countdown of, say,
   five seconds, and ignore `yes=1` from the URL entirely. Keeps the feature,
   costs a little logic.
3. Both, if you want the scheme in the store build for some reason I have not
   thought of.

### 5.2 The URL clamping logic is in the untestable target

`AppDelegate.config(countdown:quiet:)` is pure — strings in, a `Config` out —
and it sits in `Sources/Sleeppy`, where nothing can test it. It is the security
boundary for §5.1. Whatever you decide there, move the function into
`SleeppyCore` and test it; that is exactly the split `CLAUDE.md` describes, and
this function is on the wrong side of it.

### 5.3 `CFBundleVersion` will eventually go backwards

`build_app.sh` derives the build number by deleting the dots:

```bash
BUILD_NUMBER="${BUILD_NUMBER:-$(echo "$VERSION" | tr -d '.')}"
```

`1.0.0` → `100`. It is monotonic only while every component stays a single
digit. `1.0.10` → `1010`, and the next release `1.1.0` → `110` — a **decrease**,
which App Store Connect refuses at upload. There is a second, nearer problem: if
1.0.0 is rejected and you fix something, the resubmission needs a *new*
`CFBundleVersion` under the *same* marketing version, and the scheme cannot
produce one.

**Solutions:**

1. Keep a separate monotonic counter — a `BUILD` file next to `VERSION`, bumped
   every upload, never reset. Correct, and it is the thing App Store Connect
   actually wants.
2. Minimum viable: document `BUILD_NUMBER=101 ./run_task.sh 3` in `BUILD.md` as
   the resubmission path, and zero-pad the derivation
   (`1.0.10` → `010010`). Ten minutes, and it survives 1.0.0 either way.

### 5.4 Small bundle omissions

- **`ITSAppUsesNonExemptEncryption` is missing.** Add `<false/>` to
  `Info.plist`. The app uses no encryption at all, and the key stops App Store
  Connect asking on every single submission.
- **No `PrivacyInfo.xcprivacy`.** Apple's required-reason API enforcement has
  been aimed at iOS rather than macOS, and this app would declare only
  `UserDefaults` (`CA92.1`, "access info from same app"). Cheap insurance if you
  want it; not a blocker as things stand. The App Privacy answers in App Store
  Connect are required regardless — see §6.
- **`CHANGELOG.md` is a header and nothing else.** It gets its 1.0.0 entry at the
  tag, which is the standing convention here; the same text becomes the "What's
  New" field.

---

## 6. The checklist

Work top to bottom. Everything in §6.0 is a decision, and every one of them can
invalidate work done later.

### 6.0 Decide — before spending money or uploading

- [ ] **Account type**: individual (your legal name is public, forever) or
      organization (needs a legal entity + D-U-N-S). See §2.1.
- [ ] **EU storefronts**: in, and publish trader contact details — or out. §2.1.
- [ ] **App name**: confirm "Sleeppy" is available and reserve it in App Store
      Connect. Reserving is free and does not commit you to shipping.
- [ ] **Distribution story**: does the free notarized DMG stay available
      anywhere public? §2.2.
- [ ] **Store build shape**: one sleep route or three (§3.4, §3.5); URL scheme
      in or out (§5.1).

### 6.1 Code — in priority order

- [x] Power-assertion check in `WakeWatcher`, behind a protocol in `SleeppyCore`,
      with fakes in the tests. **§4.1 — highest value.** *Done 2026-08-14, by
      process rather than by aggregate count — see §4.1 for why that matters.*
- [x] Watch only `.hid` wakes; a wake the classifier cannot read leaves the Mac
      alone. *Done 2026-08-14. The cost is in `WakeReason.mayBeAccidental`.*
- [ ] First-run window pointing at the menu bar. **§3.2.**
- [ ] `SLEEPPY_STORE` compilation condition dropping `AppleScriptSleeper` and
      `PMSetSleeper` from the store build. **§3.4, §3.5.**
- [ ] Move URL clamping into `SleeppyCore`, test it, give it a countdown floor —
      or delete the scheme from the store build. **§5.1, §5.2.**
- [x] Soften the login-item failure message. **§4.3.** *Done 2026-08-14 — it
      quotes macOS and asserts nothing. The approval state is handled too.*
- [x] Screen-sharing detection, if it rides along with the assertion reader.
      **§4.2.** *Done for the automatic path; a clicked sleep still cuts a
      session off silently.*
- [ ] `swift test` green afterwards, with new tests for each of the above.

### 6.2 Bundle

- [ ] `ITSAppUsesNonExemptEncryption = false` in `Resources/Info.plist`. §5.4.
- [ ] Fix or document the `CFBundleVersion` derivation. §5.3.
- [ ] `PrivacyInfo.xcprivacy`, if you want the insurance. §5.4.
- [ ] Rebuild: `./run_task.sh 3`, then re-verify architectures, entitlements,
      embedded profile and `strings` output against §1's table.

### 6.3 Verify on a Mac — by hand, before uploading

- [ ] `docs/VERIFYING.md` §§1–3 on a **sandboxed** build
      (`SANDBOX=1 ./run_task.sh 1`), not just a direct one.
- [ ] Within that, §1's two newest subsections — **Menu shortcuts** and
      **Double-click to sleep** — have never been walked by hand on any build.
      They arrived with `0870038` and they are the parts a reviewer is most
      likely to touch, since they are what the menu now offers.
- [ ] Update §3f's expectation: no hostname in a sandboxed build. §4.4. (§4b
      already carries the caveat; §3f's table is the line that still promises an
      address.)
- [ ] **New section**: launch at login, from `/Applications`, across a reboot.
      §4.3. *Written as VERIFYING §3g; never run.*
- [ ] First launch as a stranger sees it: install from the `.pkg` into
      `/Applications`, launch, and time how long it takes to find the moon.
- [ ] Leave the live sleep click to a human, as `CLAUDE.md` requires. Never
      verify by sleeping this machine from an agent.

### 6.4 App Store Connect

- [ ] Paid Applications Agreement, banking, tax forms. **§2.3 — start early, it
      is the slowest item here.**
- [ ] Register the App ID and confirm the Mac App Store profile is current
      (the one in the tree expires **2027-05-10**).
- [ ] Support URL and privacy policy URL, both live and public. **§2.2.**
- [ ] App Privacy questionnaire: **Data Not Collected** — no network entitlement,
      nothing leaves the machine. Say so plainly.
- [ ] Age rating questionnaire (4+).
- [ ] Category: Utilities, matching the bundle.
- [ ] Description that leads with depth, not with "sleeps your Mac". §3.1.
- [ ] Screenshots: 1280×800, 1440×900, 2560×1600 or 2880×1800 — the open menu
      with real history rows, and the Preferences window. Check every pixel for
      your real name in a title bar, a path, or a username.
- [ ] Keywords, promotional text, "What's New" (from `CHANGELOG.md`).
- [ ] **Review notes** covering §3.2 (it is a menu bar app, here is where to
      look) and §3.3 (clicking it will sleep your Mac, here is how to cancel).

### 6.5 Pricing — what "one dollar everywhere" actually means

There is no $1.00 price point; the nearest is **USD 0.99**. And you do not set
one price for the world — you set a **base storefront** and a price point there,
and Apple generates every other storefront's price from it, rounded to local
convention and tax-inclusive where the law requires it. Expect ¥160, £0.99,
€1.19, and considerably less in India, Turkey and Brazil.

- [ ] Base storefront: United States, price point USD 0.99.
- [ ] Let Apple auto-generate the rest, then **read the generated table** rather
      than assuming — a handful of storefronts will surprise you.
- [ ] Availability: all storefronts, minus any excluded by the §2.1 decision.
- [ ] Confirm no storefront is blocked pending tax information. §2.3.

### 6.6 Submit

- [ ] Upload with Transporter, or
      `xcrun altool --upload-app -f outputs/Sleeppy_1.0.0_macos_universal.pkg -t macos`.
      Left manual on purpose, per `build_mas.sh`.
- [ ] Tag the release and write the 1.0.0 `CHANGELOG.md` entry — at the tag, per
      the convention here, not before.
- [ ] Expect one rejection round. §3.1 and §3.2 are the two most likely, and both
      are answerable in Resolution Center without a new build if the review notes
      were written well.

---

## 7. What not to do

- **Do not verify anything by sleeping this Mac.** Somebody is on it, possibly
  over SSH. `probe`, `status` and `--dry-run` are the whole agent-safe surface,
  and they were enough for every check in §1.
- **Do not pay for a developer account before settling §2.1.** The account type
  is the one decision here that cannot be undone.
- **Do not submit as free "just to test the pipeline".** A free version that
  people download and keep is not a rehearsal.
- **Do not add entitlements to make something work.** The store build's single
  entitlement is its best feature, and `Resources/SleeppyMAS.entitlements`
  already explains at length why the temporary exception was removed. If
  something fails under the sandbox, the answer is to remove the code, not to
  ask for permission.
- **Do not publish the DMG and the paid app at the same price of zero and one.**
  Pick a story. §2.2.
