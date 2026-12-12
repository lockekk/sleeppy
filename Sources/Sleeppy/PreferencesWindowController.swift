import AppKit
import SleeppyCore

/// A small settings window, built in code — two fields and a checkbox do not
/// justify a nib, and this way the whole UI is greppable.
final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    private let preferences: Preferences
    /// Notifies the app that the timings changed, so an already-running
    /// coordinator picks them up on its next arm.
    private let onChange: () -> Void

    private let countdownField = NSTextField()
    private let countdownStepper = NSStepper()
    private let quietField = NSTextField()
    private let quietStepper = NSStepper()
    // Reads as one sentence with the cooldown field sitting inside it:
    // "Sleep again if no action for [60] seconds after a wake".
    private let autoSleepCheckbox = NSButton(
        checkboxWithTitle: "Sleep again if no action for", target: nil, action: nil)
    private let cooldownField = NSTextField()
    private let cooldownStepper = NSStepper()
    private let doubleClickCheckbox = NSButton(
        checkboxWithTitle: "Double-click to sleep", target: nil, action: nil)
    private let remoteSessionCheckbox = NSButton(
        checkboxWithTitle: "Keep awake during SSH sessions", target: nil, action: nil)
    private let wakeOnLANCheckbox = NSButton(
        checkboxWithTitle: "Keep awake after Wake on LAN", target: nil, action: nil)
    private let launchAtLoginCheckbox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)

    private lazy var secondsFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    init(preferences: Preferences, onChange: @escaping () -> Void) {
        self.preferences = preferences
        self.onChange = onChange

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Sleeppy Preferences"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        window.delegate = self
        let content = buildContentView()
        window.contentView = content
        // Sized from the controls rather than from a number typed above. The
        // window used to carry three paragraphs explaining itself, and the
        // fixed 460×360 was cut to fit them; with those gone, anything hardcoded
        // is empty space under the last checkbox.
        window.setContentSize(content.fittingSize)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        loadFromPreferences()
        // An accessory app is never the active app, so without this the window
        // opens behind whatever the user is looking at.
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Layout

    private func buildContentView() -> NSView {
        configure(field: countdownField, stepper: countdownStepper,
                  range: Preferences.countdownRange, increment: 1,
                  action: #selector(countdownChanged))
        configure(field: quietField, stepper: quietStepper,
                  range: Preferences.quietRange, increment: 0.5,
                  action: #selector(quietChanged))
        configure(field: cooldownField, stepper: cooldownStepper,
                  range: Preferences.wakeCooldownRange, increment: 5,
                  action: #selector(cooldownChanged))

        autoSleepCheckbox.target = self
        autoSleepCheckbox.action = #selector(autoSleepToggled)
        doubleClickCheckbox.target = self
        doubleClickCheckbox.action = #selector(doubleClickToggled)
        doubleClickCheckbox.toolTip =
            "Stopping a sleep stays a single click, so a sleep already coming "
            + "is never harder to call off than it was to start."
        remoteSessionCheckbox.target = self
        remoteSessionCheckbox.action = #selector(remoteSessionsToggled)
        wakeOnLANCheckbox.target = self
        wakeOnLANCheckbox.action = #selector(wakeOnLANToggled)
        wakeOnLANCheckbox.toolTip =
            "Keeps this Mac awake indefinitely with the screen off. Needs AC power."
        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(launchAtLoginToggled)

        // The wake setting is one sentence with its number inside it, rather
        // than a checkbox and a separate "If untouched for:" row underneath.
        // Split across two rows the field read as a setting in its own right,
        // and had to be greyed out to say otherwise.
        let autoSleepRow = NSStackView(views: [
            autoSleepCheckbox, cooldownField, cooldownStepper, label("seconds after a wake"),
        ])
        autoSleepRow.orientation = .horizontal
        autoSleepRow.spacing = 6
        autoSleepRow.translatesAutoresizingMaskIntoConstraints = false

        let grid = NSGridView(views: [
            [label("Wait before sleeping:"), row(countdownField, countdownStepper), label("seconds")],
            [label("Then mouse still for:"), row(quietField, quietStepper), label("seconds")],
            // Sits with the timings: all three are about the sleep you ask for,
            // and this one is how you ask.
            [doubleClickCheckbox, NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [autoSleepRow, NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [remoteSessionCheckbox, NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [wakeOnLANCheckbox, NSGridCell.emptyContentView, NSGridCell.emptyContentView],
            [launchAtLoginCheckbox, NSGridCell.emptyContentView, NSGridCell.emptyContentView],
        ])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 12
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .leading
        // The full-width rows start at the left edge with everything else, and
        // span all three columns so their text is not clipped by the narrow
        // "seconds" column.
        for spanningRow in [2, 3, 4, 5, 6] {
            grid.mergeCells(inHorizontalRange: NSRange(location: 0, length: 3),
                            verticalRange: NSRange(location: spanningRow, length: 1))
        }

        let content = NSView()
        content.addSubview(grid)

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        return content
    }

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }

    private func row(_ field: NSTextField, _ stepper: NSStepper) -> NSStackView {
        let stack = NSStackView(views: [field, stepper])
        stack.orientation = .horizontal
        stack.spacing = 4
        return stack
    }

    private func configure(
        field: NSTextField,
        stepper: NSStepper,
        range: ClosedRange<TimeInterval>,
        increment: Double,
        action: Selector
    ) {
        field.translatesAutoresizingMaskIntoConstraints = false
        field.alignment = .right
        field.formatter = secondsFormatter
        field.target = self
        field.action = action
        field.widthAnchor.constraint(equalToConstant: 56).isActive = true

        stepper.translatesAutoresizingMaskIntoConstraints = false
        stepper.minValue = range.lowerBound
        stepper.maxValue = range.upperBound
        stepper.increment = increment
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = action
    }

    // MARK: - Values

    private func loadFromPreferences() {
        countdownField.doubleValue = preferences.countdownSeconds
        countdownStepper.doubleValue = preferences.countdownSeconds
        quietField.doubleValue = preferences.quietSeconds
        quietStepper.doubleValue = preferences.quietSeconds
        autoSleepCheckbox.state = preferences.autoSleepAfterWake ? .on : .off
        cooldownField.doubleValue = preferences.wakeCooldownSeconds
        cooldownStepper.doubleValue = preferences.wakeCooldownSeconds
        updateCooldownAvailability()
        doubleClickCheckbox.state = preferences.doubleClickToSleep ? .on : .off
        remoteSessionCheckbox.state = preferences.protectRemoteSessions ? .on : .off
        wakeOnLANCheckbox.state = preferences.keepAwakeAfterWakeOnLAN ? .on : .off
        // Awaiting approval shows as ticked: the user asked for it and macOS
        // has it registered, so an unticked box would be the app disagreeing
        // with System Settings about a thing System Settings is the record of.
        launchAtLoginCheckbox.state =
            LoginItemPolicy.onDisplay(LoginItem.state).isChecked ? .on : .off
    }

    /// The cooldown means nothing while the feature is off, and a live field
    /// under an unchecked box reads as though it still does something.
    private func updateCooldownAvailability() {
        let isOn = autoSleepCheckbox.state == .on
        cooldownField.isEnabled = isOn
        cooldownStepper.isEnabled = isOn
    }

    /// Writing through `Preferences` clamps the value, so read it straight back
    /// into both controls — otherwise typing 900 leaves "900" on screen while
    /// the stored setting is 60.
    @objc private func countdownChanged(_ sender: NSControl) {
        preferences.countdownSeconds = sender.doubleValue
        countdownField.doubleValue = preferences.countdownSeconds
        countdownStepper.doubleValue = preferences.countdownSeconds
        onChange()
    }

    @objc private func quietChanged(_ sender: NSControl) {
        preferences.quietSeconds = sender.doubleValue
        quietField.doubleValue = preferences.quietSeconds
        quietStepper.doubleValue = preferences.quietSeconds
        onChange()
    }

    /// No `onChange()`: the watcher reads its settings when a wake arrives, so
    /// there is never a running one to disturb.
    @objc private func autoSleepToggled(_ sender: NSButton) {
        preferences.autoSleepAfterWake = sender.state == .on
        updateCooldownAvailability()
    }

    /// `onChange()` here, unlike the other checkboxes: this one changes what a
    /// click means, and a sequence already counting down was started under the
    /// old rule. Cancelling it leaves nothing running whose next click would
    /// answer to a gesture the user has just changed.
    @objc private func doubleClickToggled(_ sender: NSButton) {
        preferences.doubleClickToSleep = sender.state == .on
        onChange()
    }

    /// No `onChange()` either: this is read at the moment of a click and at the
    /// moment of a wake, never held by anything already counting down.
    @objc private func remoteSessionsToggled(_ sender: NSButton) {
        preferences.protectRemoteSessions = sender.state == .on
    }

    @objc private func wakeOnLANToggled(_ sender: NSButton) {
        preferences.keepAwakeAfterWakeOnLAN = sender.state == .on
    }

    @objc private func cooldownChanged(_ sender: NSControl) {
        preferences.wakeCooldownSeconds = sender.doubleValue
        cooldownField.doubleValue = preferences.wakeCooldownSeconds
        cooldownStepper.doubleValue = preferences.wakeCooldownSeconds
    }

    @objc private func launchAtLoginToggled(_ sender: NSButton) {
        let wanted = sender.state == .on
        var failure: String?
        do {
            try LoginItem.setEnabled(wanted)
        } catch {
            // Whatever ServiceManagement said, verbatim. The app does not know
            // why it refused and used to guess at a cause — "an unsigned build,
            // or somewhere other than Applications" — which is simply false for
            // anything installed from the App Store.
            failure = error.localizedDescription
        }

        // Read the system again rather than trusting the call: registering an
        // unapproved login item succeeds without throwing and leaves it off.
        let presentation = LoginItemPolicy.afterToggle(
            wanted: wanted, state: LoginItem.state, failure: failure)
        sender.state = presentation.isChecked ? .on : .off
        show(presentation)
    }

    private func show(_ presentation: LoginItemPolicy.Presentation) {
        guard let title = presentation.alertTitle, let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = presentation.alertBody ?? ""
        if presentation.offersSettings {
            alert.addButton(withTitle: "Open Login Items")
        }
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window) { response in
            guard presentation.offersSettings, response == .alertFirstButtonReturn
            else { return }
            LoginItem.openSystemSettings()
        }
    }

    // MARK: - NSWindowDelegate

    /// Committing the field on close catches a typed value the user never
    /// tabbed or returned out of.
    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
    }
}
