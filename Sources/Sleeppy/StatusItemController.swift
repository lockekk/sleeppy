import AppKit
import QuartzCore
import SleeppyCore

/// The menu bar item: icon, countdown readout, and the click that arms it.
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let history: SleepHistory
    private let formatter = SleepHistoryFormatter()

    /// How many past sleeps the History submenu lists.
    private static let recentCount = 5

    /// How wide the item sits when there is no countdown in it.
    ///
    /// Left to size itself, an idle item is 31pt — the 15pt moon and 8pt either
    /// side. That is a small target for a click that is the entire interface,
    /// and it caps the tooltip too: `NSView.toolTip` covers the view's bounds
    /// and can reach no further than the item does. This is 12.5pt either side
    /// instead, which the neighbouring icons don't notice.
    ///
    /// The moon stays centred at any width — measured on this Mac at 36, 40, 44
    /// and 48, equal gaps every time — so the number is free to move.
    private static let idleWidth: CGFloat = 40

    /// Mirrors the left click, so the menu never offers a different verb from
    /// the one the icon is currently answering to.
    private let actionItem = NSMenuItem(title: "Sleep Now", action: nil, keyEquivalent: "")
    /// The only way out of the sequence, now that clicking pauses instead of
    /// cancelling. Hidden while there is nothing to cancel.
    private let cancelItem = NSMenuItem(title: "Cancel Sleep", action: nil, keyEquivalent: "")
    /// The opposite verb to everything else in here, so it sits with the other
    /// two rather than down among the reading matter.
    ///
    /// A submenu now that a hold can have a length. The item itself is ticked
    /// while either kind is on and names the end of a timed one, so the state
    /// reads without opening anything.
    private let keepAwakeItem = NSMenuItem(title: "Keep Awake", action: nil, keyEquivalent: "")
    private let keepAwakeSubmenu = NSMenu()
    /// The switch as it always was: first, and with the key it always had.
    private let indefinitelyItem = NSMenuItem(title: "Indefinitely", action: nil, keyEquivalent: "")
    /// "For 2 h 00 min", titled from the adjusters under it and following them
    /// while the menu is open. Choosing it starts a hold that long from now,
    /// which during a timed hold is how it gets more time.
    private let timedItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let durationItem = NSMenuItem()
    private let durationView: KeepAwakeDurationView
    /// How either kind is held, not a third kind, so it is a checkbox beside
    /// both. There whether or not anything is held: ticked while off, it is
    /// how the next hold will go.
    private let displaySeparator = NSMenuItem.separator()
    private let letsDisplaySleepItem = NSMenuItem(
        title: "Allow Display Auto Off", action: nil, keyEquivalent: "")
    /// The rest is there only while something is held.
    private let keepAwakeSeparator = NSMenuItem.separator()
    private let timeLeftItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let turnOffItem = NSMenuItem(title: "Cancel Awake", action: nil, keyEquivalent: "")
    private let keepAwakeFormatter = KeepAwakeFormatter()
    private let lastSleepItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let historyItem = NSMenuItem(title: "Sleep History", action: nil, keyEquivalent: "")
    private let historySubmenu = NSMenu()

    /// What the two publishers last said. Kept so either can be re-rendered
    /// without the other's news going stale; see `refresh()`.
    private var phase: SleepPhase = .idle
    private var watchRemaining: TimeInterval?
    /// Whether the Mac is being held awake, and until when. Not a phase and not
    /// a watch — it outlives both — so it rides alongside them and only ever
    /// changes the icon, the idle tooltip and its own submenu.
    private var keepAwakeState: KeepAwake.State = .off
    private var keepAwakeLetsDisplaySleep: Bool

    /// Decides whether the stillness readout is pulsing. Stateful across
    /// frames, and reset whenever the sequence leaves the stillness wait.
    private var blink = SettlingBlink()

    /// A left click, with `NSEvent.clickCount` — what it means depends on the
    /// phase, the double-click setting and whether Keep Awake is on, which is
    /// `ClickPolicy`'s business rather than this one's.
    var onClick: ((Int) -> Void)?
    /// The menu's own item. A menu selection names its action and is deliberate
    /// in a way a stray click is not, so it never asks for a second click.
    var onToggle: (() -> Void)?
    var onCancel: (() -> Void)?
    var onToggleKeepAwake: (() -> Void)?
    /// A timed hold, of the length the menu is showing. Handed over with it, so
    /// the hold can never be a different length from the item that started it.
    var onKeepAwakeFor: ((KeepAwakeDuration) -> Void)?
    var onTurnOffKeepAwake: (() -> Void)?
    var onToggleLetsDisplaySleep: (() -> Void)?
    /// The adjusters moved. Kept, so the length is still there next time.
    var onKeepAwakeDurationChange: ((KeepAwakeDuration) -> Void)?
    var onOpenPreferences: (() -> Void)?

    /// Whether starting a sleep currently takes a double click. Read when the
    /// tooltip is built, so the setting is not invisible until a click fails to
    /// do anything.
    ///
    /// Handed in at init rather than assigned afterwards like the callbacks
    /// above, because the first render happens *during* init: as a settable
    /// property it was still nil then, and the first tooltip of the session
    /// said "click to sleep" on a Mac set to want two — right again from the
    /// next phase change on, which made it look like a glitch rather than a
    /// wiring order.
    private let requiresDoubleClick: () -> Bool

    /// `keepAwakeDuration` is where the adjusters start; from then on they are
    /// the record of it, and report each change through the callback.
    /// `keepAwakeLetsDisplaySleep` is where the checkbox starts, and from then
    /// on it follows `renderKeepAwake`.
    init(
        history: SleepHistory,
        requiresDoubleClick: @escaping () -> Bool,
        keepAwakeDuration: KeepAwakeDuration,
        keepAwakeLetsDisplaySleep: Bool
    ) {
        self.history = history
        self.requiresDoubleClick = requiresDoubleClick
        self.durationView = KeepAwakeDurationView(duration: keepAwakeDuration)
        self.keepAwakeLetsDisplaySleep = keepAwakeLetsDisplaySleep
        super.init()
        configureButton()
        buildMenu()
        render(.idle)
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.image = Self.icon
        button.imagePosition = .imageLeading
        // Without this the countdown digits sit on the icon's baseline and
        // jitter as the glyph width changes between 5 and 1.
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private static var icon: NSImage? {
        let image = NSImage(
            systemSymbolName: "moon.zzz.fill",
            accessibilityDescription: "Sleeppy"
        )
        // Template mode is what makes it invert correctly in dark mode and when
        // the menu bar item is selected.
        image?.isTemplate = true
        return image
    }

    /// What the item wears while sleep is being held off.
    ///
    /// A cup rather than a crossed-out moon: it is the idiom every other app
    /// that does this uses — Caffeine on Linux, KeepingYouAwake here — and it
    /// reads at menu bar size, which a moon with a line through it does not.
    private static var awakeIcon: NSImage? {
        let image = NSImage(
            systemSymbolName: "cup.and.saucer.fill",
            accessibilityDescription: "Sleeppy — keeping this Mac awake"
        )
        image?.isTemplate = true
        return image
    }

    private func buildMenu() {
        // Assigned here rather than at the property, so the targets set at the
        // end of this method have an action to attach to.
        actionItem.action = #selector(toggleSleep)
        // The key follows the verb, which changes with the phase; see
        // `setAction`. It is set here as well so the item is never briefly
        // shown without one.
        actionItem.keyEquivalent = Self.sleepKey
        menu.addItem(actionItem)
        cancelItem.action = #selector(cancelSleep)
        // ⌘C, and not the ⌘. this obviously wants to be: every key here is live
        // only while the menu is tracking, and during tracking macOS reads ⌘.
        // as Escape and dismisses the menu, so an item holding it can never be
        // reached. Nothing in this menu copies anything, so the letter is free
        // for the verb on the item.
        cancelItem.keyEquivalent = "c"
        cancelItem.isHidden = true
        menu.addItem(cancelItem)
        buildKeepAwakeMenu()
        menu.addItem(keepAwakeItem)
        menu.addItem(.separator())

        // Rebuilt from history every time the menu opens; see refreshHistory().
        lastSleepItem.isEnabled = false
        menu.addItem(lastSleepItem)
        historyItem.submenu = historySubmenu
        menu.addItem(historyItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",")
        menu.addItem(withTitle: "About Sleeppy", action: #selector(about), keyEquivalent: "")
        // Not in a store build: App Review refuses a link out to take money.
        #if !SLEEPPY_STORE
        menu.addItem(withTitle: "Support Sleeppy…", action: #selector(support), keyEquivalent: "")
        #endif
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Sleeppy", action: #selector(quit), keyEquivalent: "q")

        menu.items.forEach { item in
            if item.action != nil { item.target = self }
        }
    }

    private func buildKeepAwakeMenu() {
        indefinitelyItem.action = #selector(toggleKeepAwake)
        // ⌘K, free for the same reason ⌘C was: nothing in a status menu is a
        // system hotkey, and these are live only while the menu is open. It
        // went into the submenu with the item it always belonged to.
        indefinitelyItem.keyEquivalent = Self.keepAwakeKey
        timedItem.action = #selector(keepAwakeTimed)
        timedItem.keyEquivalent = Self.keepAwakeTimedKey
        durationItem.view = durationView
        durationView.onChange = { [weak self] duration in
            guard let self else { return }
            self.timedItem.title = self.timedTitle(duration)
            self.onKeepAwakeDurationChange?(duration)
        }
        letsDisplaySleepItem.action = #selector(toggleLetsDisplaySleep)
        turnOffItem.action = #selector(turnOffKeepAwake)

        // By hand, because left to itself the menu disables every item without
        // an action, and the adjusters' item has none — its buttons do the
        // work, and a disabled item is no place to leave them.
        keepAwakeSubmenu.autoenablesItems = false
        timeLeftItem.isEnabled = false
        for item in [indefinitelyItem, timedItem, durationItem,
                     displaySeparator, letsDisplaySleepItem,
                     keepAwakeSeparator, timeLeftItem, turnOffItem] {
            if item.action != nil { item.target = self }
            keepAwakeSubmenu.addItem(item)
        }
        keepAwakeItem.submenu = keepAwakeSubmenu
        refreshKeepAwake(now: Date())
    }

    private func timedTitle(_ duration: KeepAwakeDuration) -> String {
        "For " + keepAwakeFormatter.duration(duration)
    }

    /// The Keep Awake item and its submenu, for the state they are in. Called
    /// when the state changes and again just before the menu opens, since the
    /// time left is only true at the moment it is read.
    private func refreshKeepAwake(now: Date) {
        let isOn = keepAwakeState != .off
        keepAwakeItem.state = isOn ? .on : .off
        indefinitelyItem.state = keepAwakeState == .indefinite ? .on : .off
        letsDisplaySleepItem.state = keepAwakeLetsDisplaySleep ? .on : .off
        timedItem.title = timedTitle(durationView.duration)
        keepAwakeSeparator.isHidden = !isOn
        turnOffItem.isHidden = !isOn

        guard case let .until(end) = keepAwakeState else {
            keepAwakeItem.title = "Keep Awake"
            timedItem.state = .off
            timeLeftItem.isHidden = true
            return
        }
        keepAwakeItem.title = "Keep Awake until " + keepAwakeFormatter.endTime(end, now: now)
        timedItem.state = .on
        timeLeftItem.title = keepAwakeFormatter.timeLeft(until: end, now: now)
        timeLeftItem.isHidden = false
    }

    /// Rebuilds the history section. Called just before the menu opens, so the
    /// relative times ("5 min ago") are never stale.
    private func refreshHistory() {
        let now = Date()
        lastSleepItem.title = formatter.lastSleepSummary(history.last, now: now)

        historySubmenu.removeAllItems()

        let today = SleepStats(history.records(onSameDayAs: now))
        let todayItem = NSMenuItem(title: "Today: " + formatter.statsSummary(today),
                                   action: nil, keyEquivalent: "")
        todayItem.isEnabled = false
        historySubmenu.addItem(todayItem)

        let recent = history.recent(Self.recentCount)
        if !recent.isEmpty {
            historySubmenu.addItem(.separator())
            for record in recent {
                let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
                item.isEnabled = false
                // Monospaced digits keep the times and durations in columns.
                item.attributedTitle = NSAttributedString(
                    string: formatter.row(record, now: now),
                    attributes: [.font: NSFont.monospacedDigitSystemFont(
                        ofSize: NSFont.systemFontSize, weight: .regular)]
                )
                historySubmenu.addItem(item)
            }
            historySubmenu.addItem(.separator())
            let clear = NSMenuItem(title: "Clear History", action: #selector(clearHistory), keyEquivalent: "")
            clear.target = self
            historySubmenu.addItem(clear)
        }

        historyItem.isEnabled = true
    }

    @objc private func statusItemClicked() {
        // A left click is the whole interface — it must not cost a menu.
        // The menu is on right-click, which NSStatusItem only offers by
        // attaching it, clicking it open, then detaching so the next left
        // click still reaches the action above.
        let isRightClick = NSApp.currentEvent.map { event in
            event.type == .rightMouseUp || event.modifierFlags.contains(.control)
        } ?? false

        if isRightClick {
            refreshHistory()
            refreshKeepAwake(now: Date())
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            // Both clicks of a double click arrive here, as 1 and then 2. No
            // event means no gesture to count, so it reads as a plain click.
            onClick?(NSApp.currentEvent?.clickCount ?? 1)
        }
    }

    @objc private func clearHistory() {
        history.clear()
    }

    @objc private func toggleSleep() {
        onToggle?()
    }

    @objc private func cancelSleep() {
        onCancel?()
    }

    @objc private func toggleKeepAwake() {
        onToggleKeepAwake?()
    }

    @objc private func keepAwakeTimed() {
        onKeepAwakeFor?(durationView.duration)
    }

    @objc private func turnOffKeepAwake() {
        onTurnOffKeepAwake?()
    }

    @objc private func toggleLetsDisplaySleep() {
        onToggleLetsDisplaySleep?()
    }

    @objc private func openPreferences() {
        onOpenPreferences?()
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        // The standard panel writes "Version 1.0.0 (100)". The bracketed half is
        // CFBundleVersion — a number made by deleting the dots from the version,
        // which means nothing to anyone reading it. The key still has to exist
        // in the bundle, since the App Store uses it to tell two uploads apart;
        // it just has no business on screen.
        //
        // `.version` is that bracketed build number. `.applicationVersion` is
        // the "1.0.0" beside it, and blanking that one instead leaves the panel
        // falling back to CFBundleVersion — "Version 100", which is worse than
        // what it replaced.
        NSApp.orderFrontStandardAboutPanel(options: [.version: ""])
    }

    #if !SLEEPPY_STORE
    @objc private func support() {
        NSWorkspace.shared.open(URL(string: "https://ko-fi.com/lockekk")!)
    }
    #endif

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// The stillness wait, as a level filling upward inside one braille cell.
    ///
    /// It used to be a row of one, two, then three dots, which changed the
    /// width of the item at every step — and since a twitch of the mouse buys
    /// back the whole quiet window, the count kept collapsing to one and
    /// climbing again, sliding the moon and every icon left of it back and
    /// forth for as long as the wait lasted. One cell that fills instead of a
    /// row that grows has no width to change: measured on this Mac, all 256
    /// braille cells draw at exactly 8.89pt, which is not true of the obvious
    /// alternatives — `█` is 0.66pt wider than the block characters below it,
    /// and would have put the jump back in the last step before sleep.
    ///
    /// It is also within a point of a digit's width, so the handover from the
    /// countdown barely moves the item either.
    private static let settlingLevels = ["⣀", "⣤", "⣶", "⣿"]

    /// Which rung is showing. Absolute thresholds rather than a fraction of the
    /// quiet window, so this needs no knowledge of the configured total.
    private static func settlingLevel(_ quietRemaining: TimeInterval) -> Int {
        switch quietRemaining {
        case ..<0.5: return 3
        case ..<1.0: return 2
        case ..<1.5: return 1
        default: return 0
        }
    }

    /// The dim half of the pulse. Faded rather than blanked: a cell that
    /// vanishes and comes back reads as a fault, where one that breathes reads
    /// as waiting. It is the same glyph either way, so nothing moves.
    private static let pulsedRed = NSColor.systemRed.withAlphaComponent(0.3)

    /// Sits the bottom of the cell level with the bottom of the moon.
    ///
    /// Measured rather than reasoned about: the button was rendered to a bitmap
    /// and the lowest inked pixel of each found, for offsets from -3 to +1. The
    /// two come out level anywhere in roughly -1.1 to -0.1, and this is the
    /// middle of that band. An earlier value matched the *text* baseline
    /// instead, which left the cell floating 3pt clear of the icon's feet.
    ///
    /// Note the sign: text moves up as this grows, so a negative offset lowers
    /// the cell. Braille draws high in its em box, not low as its descender
    /// suggests.
    private static let brailleBaselineOffset: CGFloat = -0.6

    /// Monospaced digits, or the countdown jitters as the glyphs change width.
    private static var titleFont: NSFont {
        .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }

    /// The countdown turns red once it is down to this many seconds, so an
    /// imminent sleep is obvious without reading the digit. Compared against
    /// the *displayed* second rather than the raw remainder, so the colour
    /// changes on the same tick the number does.
    private static let urgentSeconds = 5

    /// Ceiling, so a fresh 5-second countdown reads "5" and not "4", and the
    /// last fraction of a second still reads "1" rather than "0".
    private static func displayedSeconds(_ remaining: TimeInterval) -> Int {
        max(1, Int(remaining.rounded(.up)))
    }

    /// Colour only reaches the menu bar through an attributed title, which also
    /// ignores `button.font` — hence the monospaced digits being re-applied
    /// here, or the countdown starts jittering again.
    ///
    /// No colour means a plain title, which is not the same thing as asking for
    /// the label colour: a plain title inverts with the menu bar and stays
    /// legible while the item is highlighted with the menu open.
    private func setTitle(_ text: String, color: NSColor? = nil) {
        guard let button = statusItem.button else { return }

        // Content-sized whenever there is something to read, and never narrower
        // than `idleWidth` when there isn't. A fixed length would clip a
        // countdown; `variableLength` alone shrinks the item to the glyph.
        statusItem.length = text.isEmpty ? Self.idleWidth : NSStatusItem.variableLength
        guard let color else {
            button.title = text
            return
        }
        button.attributedTitle = NSAttributedString(
            string: text,
            attributes: [.font: Self.titleFont, .foregroundColor: color]
        )
    }

    /// The stillness readout, which needs a baseline nudge the other titles
    /// don't. Never empty, so the idle width never applies.
    private func setBraille(_ cell: String, color: NSColor) {
        guard let button = statusItem.button else { return }
        statusItem.length = NSStatusItem.variableLength
        button.attributedTitle = NSAttributedString(
            string: " " + cell,
            attributes: [
                .font: Self.titleFont,
                .foregroundColor: color,
                .baselineOffset: Self.brailleBaselineOffset,
            ]
        )
    }

    /// Reflects the keep-awake switch: ticks in the menu, a cup in place of the
    /// moon, and a tooltip that says what the cup means, until when, and
    /// whether the screen is being let go dark under it.
    func renderKeepAwake(_ state: KeepAwake.State, letsDisplaySleep: Bool) {
        keepAwakeState = state
        keepAwakeLetsDisplaySleep = letsDisplaySleep
        refreshKeepAwake(now: Date())
        refresh()
    }

    /// Reflects a phase in the menu bar. Called on every tick, so it does no
    /// work beyond setting a title and a tooltip.
    func render(_ phase: SleepPhase) {
        self.phase = phase
        refresh()
    }

    /// Seconds left of the wake watch, or nil when nothing is being watched.
    /// Called once a second while a watch runs.
    func renderWatch(_ remaining: TimeInterval?) {
        watchRemaining = remaining
        refresh()
    }

    /// The driver's phase and the watch's countdown are published by two
    /// different objects that neither know about each other, and they share one
    /// line of menu bar. The phase wins whenever a sequence is running: a watch
    /// only ever runs while the driver is idle, and the instant it ends it arms
    /// the driver, whose own readout takes the line over.
    private func refresh() {
        // The icon says which of the two things this app does is in force, and
        // it survives every phase: a sequence can run while the switch is on,
        // for the second it takes the arming to turn it off.
        statusItem.button?.image = keepAwakeState != .off ? Self.awakeIcon : Self.icon

        // The pulse is measured across frames of one stillness wait. Anywhere
        // else the history is stale, and a wait that opened on the dim half of
        // an old pulse would flicker on its first frame.
        if case .settling = phase {} else { blink.reset() }

        if case .idle = phase, let watchRemaining {
            applyWatch(watchRemaining)
        } else {
            apply(phase)
        }
    }

    /// The Mac woke on its own and nothing has been touched since.
    ///
    /// Dimmed and in `m:ss`, so it reads as distinct from the sleep somebody
    /// asked for: that one counts bare seconds and turns red. Nothing is
    /// imminent here — any input at all calls this off — and it should not look
    /// as though it is.
    private func applyWatch(_ remaining: TimeInterval) {
        guard let button = statusItem.button else { return }
        let readout = WakeWatchReadout.title(remaining: remaining)
        setTitle(" \(readout)", color: .secondaryLabelColor)
        button.toolTip = "Woke untouched — sleeping in \(readout) · touch anything to cancel"
        setAction("Sleep Now", key: Self.sleepKey)
        // The watch is the one thing on screen that nobody asked for, so the
        // way out of it stays in the menu rather than depending on the user
        // knowing that touching the mouse is enough.
        cancelItem.isHidden = false
    }

    /// ⌘S starts a sleep; ⌘P holds one and lets it go again, the way a play
    /// button is also the pause button. Both are only live while the menu is
    /// open — a status menu's key equivalents are not system-wide hotkeys.
    private static let sleepKey = "s"
    private static let pauseKey = "p"
    private static let keepAwakeKey = "k"
    private static let keepAwakeTimedKey = "t"

    /// The action item's verb and its key, always together: an item whose title
    /// changes with the phase but whose shortcut doesn't would be lying about
    /// one of the two.
    private func setAction(_ title: String, key: String) {
        actionItem.title = title
        actionItem.keyEquivalent = key
    }

    /// Names the gesture that starts or continues a sleep, or over the cup
    /// cancels Keep Awake, so the tooltips ask for the one that will actually
    /// work.
    private var startGesture: String {
        requiresDoubleClick() ? "double-click" : "click"
    }

    /// What the cup means, when there is one. The end of a timed hold goes in
    /// as a clock time, which stays true for as long as the tooltip is up; a
    /// time left would be stale the minute after it was set.
    private var idleTooltip: String {
        switch keepAwakeState {
        case .off:
            return "Sleeppy — \(startGesture) to sleep"
        case .indefinite:
            return "Keep Awake is on — this Mac will not sleep on its own"
                + "\(displayClause) · \(startGesture) to cancel it"
        case let .until(end):
            let endTime = keepAwakeFormatter.endTime(end, now: Date())
            return "Keep Awake until \(endTime) — this Mac will not sleep on its own "
                + "until then\(displayClause) · \(startGesture) to cancel it"
        }
    }

    /// A dark screen over a cup would otherwise read as the switch not working.
    private var displayClause: String {
        keepAwakeLetsDisplaySleep ? ", though its display can turn off" : ""
    }

    private func apply(_ phase: SleepPhase) {
        guard let button = statusItem.button else { return }

        switch phase {
        case .idle:
            setTitle("")
            button.toolTip = idleTooltip
            setAction("Sleep Now", key: Self.sleepKey)
            cancelItem.isHidden = true

        case let .counting(remaining):
            let seconds = Self.displayedSeconds(remaining)
            let urgent: NSColor? = seconds <= Self.urgentSeconds ? .systemRed : nil
            setTitle(" \(seconds)", color: urgent)
            button.toolTip = "Sleeping shortly — click to pause"
            setAction("Pause Sleep", key: Self.pauseKey)
            cancelItem.isHidden = false

        case let .settling(quietRemaining):
            // The cell fills as stillness accumulates and drops back to its
            // bottom rung the moment the mouse moves, so the reset is visible
            // rather than the item just sitting there looking stuck. Red
            // throughout: this is strictly closer to sleep than the last red
            // second of countdown.
            //
            // A hand that never comes off holds the cell on that bottom rung
            // indefinitely, where nothing about it changes and it reads as
            // stopped. Pulsing while the input keeps arriving says otherwise.
            let dimmed = blink.shouldDim(quietRemaining: quietRemaining, now: CACurrentMediaTime())
            setBraille(Self.settlingLevels[Self.settlingLevel(quietRemaining)],
                       color: dimmed ? Self.pulsedRed : .systemRed)
            button.toolTip = "Waiting for the mouse to hold still — click to pause"
            setAction("Pause Sleep", key: Self.pauseKey)
            cancelItem.isHidden = false

        case let .paused(remaining):
            // A dimmed colour rather than brackets or a pause glyph: the readout
            // keeps saying what it was saying, visibly held. Never red — nothing
            // is imminent while it is paused.
            //
            // Zero remaining means it was held during the stillness wait, and
            // resuming starts that wait over, so it is held at the bottom rung
            // rather than at a level it will not come back to.
            if remaining > 0 {
                setTitle(" \(Self.displayedSeconds(remaining))", color: .secondaryLabelColor)
            } else {
                setBraille(Self.settlingLevels[0], color: .secondaryLabelColor)
            }
            button.toolTip = "Paused — \(startGesture) to continue"
            setAction("Continue Sleep", key: Self.pauseKey)
            cancelItem.isHidden = false

        case .sleeping:
            setTitle("")
            button.toolTip = "Going to sleep…"
            setAction("Sleep Now", key: Self.sleepKey)
            cancelItem.isHidden = true
        }
    }
}
