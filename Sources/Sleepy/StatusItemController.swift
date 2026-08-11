import AppKit
import SleepyCore

/// The menu bar item: icon, countdown readout, and the click that arms it.
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let history: SleepHistory
    private let formatter = SleepHistoryFormatter()

    /// How many past sleeps the History submenu lists.
    private static let recentCount = 5

    private let lastSleepItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let historyItem = NSMenuItem(title: "Sleep History", action: nil, keyEquivalent: "")
    private let historySubmenu = NSMenu()

    /// Left click — arm, or cancel if already armed.
    var onToggle: (() -> Void)?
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
            accessibilityDescription: "Sleepy"
        )
        // Template mode is what makes it invert correctly in dark mode and when
        // the menu bar item is selected.
        image?.isTemplate = true
        return image
    }

    private func buildMenu() {
        menu.addItem(withTitle: "Sleep Now", action: #selector(sleepNow), keyEquivalent: "")
        menu.addItem(.separator())

        // Rebuilt from history every time the menu opens; see refreshHistory().
        lastSleepItem.isEnabled = false
        menu.addItem(lastSleepItem)
        historyItem.submenu = historySubmenu
        menu.addItem(historyItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",")
        menu.addItem(withTitle: "About Sleepy", action: #selector(about), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Sleepy", action: #selector(quit), keyEquivalent: "q")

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

    @objc private func sleepNow() {
        onToggle?()
    }

    @objc private func openPreferences() {
        onOpenPreferences?()
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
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

    /// Reflects a phase in the menu bar. Called on every tick, so it does no
    /// work beyond setting a title and a tooltip.
    func render(_ phase: SleepPhase) {
        guard let button = statusItem.button else { return }

        switch phase {
        case .idle:
            button.title = ""
            button.toolTip = "Sleepy — click to sleep"
            menu.item(at: 0)?.title = "Sleep Now"

        case let .counting(remaining):
            // Ceiling, so a fresh 5-second countdown reads "5" and not "4".
            button.title = " \(max(1, Int(remaining.rounded(.up))))"
            button.toolTip = "Sleeping shortly — click to cancel"
            menu.item(at: 0)?.title = "Cancel Sleep"

        case let .settling(quietRemaining):
            // Dots fill up as stillness accumulates and drop back to one the
            // moment the mouse moves, so the reset is visible rather than the
            // item just sitting there looking stuck.
            button.title = " " + String(repeating: "·", count: Self.settlingDots(quietRemaining))
            button.toolTip = "Waiting for the mouse to hold still — click to cancel"
            menu.item(at: 0)?.title = "Cancel Sleep"

        case .sleeping:
            button.title = ""
            button.toolTip = "Going to sleep…"
            menu.item(at: 0)?.title = "Sleep Now"
        }
    }
}
