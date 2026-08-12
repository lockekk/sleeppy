import AppKit
import SleeppyCore

/// The menu bar item: icon, countdown readout, and the click that arms it.
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let history: SleepHistory
    private let formatter = SleepHistoryFormatter()

    /// How many past sleeps the History submenu lists.
    private static let recentCount = 5

    /// Mirrors the left click, so the menu never offers a different verb from
    /// the one the icon is currently answering to.
    private let actionItem = NSMenuItem(title: "Sleep Now", action: nil, keyEquivalent: "")
    /// The only way out of the sequence, now that clicking pauses instead of
    /// cancelling. Hidden while there is nothing to cancel.
    private let cancelItem = NSMenuItem(title: "Cancel Sleep", action: nil, keyEquivalent: "")
    private let lastSleepItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let historyItem = NSMenuItem(title: "Sleep History", action: nil, keyEquivalent: "")
    private let historySubmenu = NSMenu()

    /// Left click — arm, pause, or resume, depending on where the sequence is.
    var onToggle: (() -> Void)?
    var onCancel: (() -> Void)?
    var onOpenPreferences: (() -> Void)?

    init(history: SleepHistory) {
        self.history = history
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

    private func buildMenu() {
        // Assigned here rather than at the property, so the targets set at the
        // end of this method have an action to attach to.
        actionItem.action = #selector(toggleSleep)
        menu.addItem(actionItem)
        cancelItem.action = #selector(cancelSleep)
        cancelItem.isHidden = true
        menu.addItem(cancelItem)
        menu.addItem(.separator())

        // Rebuilt from history every time the menu opens; see refreshHistory().
        lastSleepItem.isEnabled = false
        menu.addItem(lastSleepItem)
        historyItem.submenu = historySubmenu
        menu.addItem(historyItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",")
        menu.addItem(withTitle: "About Sleeppy", action: #selector(about), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Sleeppy", action: #selector(quit), keyEquivalent: "q")

        menu.items.forEach { item in
            if item.action != nil { item.target = self }
        }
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
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            onToggle?()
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

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// Absolute thresholds rather than a fraction of the quiet window, so this
    /// needs no knowledge of the configured total.
    private static func settlingDots(_ quietRemaining: TimeInterval) -> Int {
        switch quietRemaining {
        case ..<0.5: return 3
        case ..<1.0: return 2
        default: return 1
        }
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
        guard let color else {
            button.title = text
            return
        }
        button.attributedTitle = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(
                    ofSize: NSFont.systemFontSize, weight: .regular),
                .foregroundColor: color,
            ]
        )
    }

    /// Reflects a phase in the menu bar. Called on every tick, so it does no
    /// work beyond setting a title and a tooltip.
    func render(_ phase: SleepPhase) {
        guard let button = statusItem.button else { return }

        switch phase {
        case .idle:
            setTitle("")
            button.toolTip = "Sleeppy — click to sleep"
            actionItem.title = "Sleep Now"
            cancelItem.isHidden = true

        case let .counting(remaining):
            let seconds = Self.displayedSeconds(remaining)
            let urgent: NSColor? = seconds <= Self.urgentSeconds ? .systemRed : nil
            setTitle(" \(seconds)", color: urgent)
            button.toolTip = "Sleeping shortly — click to pause"
            actionItem.title = "Pause Sleep"
            cancelItem.isHidden = false

        case let .settling(quietRemaining):
            // Dots fill up as stillness accumulates and drop back to one the
            // moment the mouse moves, so the reset is visible rather than the
            // item just sitting there looking stuck. Red throughout: this is
            // strictly closer to sleep than the last red second of countdown.
            setTitle(" " + String(repeating: "·", count: Self.settlingDots(quietRemaining)),
                     color: .systemRed)
            button.toolTip = "Waiting for the mouse to hold still — click to pause"
            actionItem.title = "Pause Sleep"
            cancelItem.isHidden = false

        case let .paused(remaining):
            // A dimmed colour rather than brackets or a pause glyph: the readout
            // keeps saying what it was saying, visibly held. Never red — nothing
            // is imminent while it is paused.
            let held = remaining > 0 ? "\(Self.displayedSeconds(remaining))" : "·"
            setTitle(" \(held)", color: .secondaryLabelColor)
            button.toolTip = "Paused — click to continue"
            actionItem.title = "Continue Sleep"
            cancelItem.isHidden = false

        case .sleeping:
            setTitle("")
            button.toolTip = "Going to sleep…"
            actionItem.title = "Sleep Now"
            cancelItem.isHidden = true
        }
    }
}
