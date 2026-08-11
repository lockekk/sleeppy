import AppKit
import SleepyCore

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
    private let autoSleepCheckbox = NSButton(
        checkboxWithTitle: "Sleep again after an accidental wake", target: nil, action: nil)
    private let cooldownField = NSTextField()
    private let cooldownStepper = NSStepper()
    private let remoteSessionCheckbox = NSButton(
        checkboxWithTitle: "Keep remote logins connected", target: nil, action: nil)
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
        window.title = "Sleepy Preferences"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        window.delegate = self
        window.contentView = buildContentView()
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
                  range: Preferences.wakeCooldownRange, increment: 15,
                  action: #selector(cooldownChanged))

        autoSleepCheckbox.target = self
        autoSleepCheckbox.action = #selector(autoSleepToggled)
        remoteSessionCheckbox.target = self
        remoteSessionCheckbox.action = #selector(remoteSessionsToggled)
        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(launchAtLoginToggled)

        let grid = NSGridView(views: [
            [label("Wait before sleeping:"), row(countdownField, countdownStepper), label("seconds")],
            [label("Then mouse still for:"), row(quietField, quietStepper), label("seconds")],
            [NSGridCell.emptyContentView, autoSleepCheckbox, NSGridCell.emptyContentView],
            [label("If untouched for:"), row(cooldownField, cooldownStepper), label("seconds")],
            [NSGridCell.emptyContentView, remoteSessionCheckbox, NSGridCell.emptyContentView],
            [NSGridCell.emptyContentView, launchAtLoginCheckbox, NSGridCell.emptyContentView],
        ])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 12
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        // Let the checkbox labels run past the narrow "seconds" column instead
        // of being clipped by it.
        for checkboxRow in [2, 4, 5] {
            grid.mergeCells(inHorizontalRange: NSRange(location: 1, length: 2),
                            verticalRange: NSRange(location: checkboxRow, length: 1))
        }

        let explanation = NSTextField(wrappingLabelWithString:
            "Clicking the menu bar icon waits out the countdown, then holds off "
            + "until the mouse has stopped moving — so a hand still on the mouse "
            + "can’t wake the Mac straight back up.\n\n"
            + "After a wake that a keyboard or mouse could have caused, Sleepy "
            + "watches for a while: touch anything at all and it stands down, "
            + "otherwise it puts the Mac back to sleep. A wake from the lid, the "
            + "power button or the network is left alone.\n\n"
            + "Somebody logged in over SSH is working without touching this "
            + "keyboard, so Sleepy checks: a click asks you to confirm first, "
            + "and an automatic sleep stands down entirely. Screen sharing "
            + "opens no terminal, so it can’t be seen this way.")
        explanation.translatesAutoresizingMaskIntoConstraints = false
        explanation.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        explanation.textColor = .secondaryLabelColor

        let content = NSView()
        content.addSubview(grid)
        content.addSubview(explanation)

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),

            explanation.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 18),
            explanation.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            explanation.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            explanation.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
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
        remoteSessionCheckbox.state = preferences.protectRemoteSessions ? .on : .off
        launchAtLoginCheckbox.state = LoginItem.isEnabled ? .on : .off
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

    /// No `onChange()` either: this is read at the moment of a click and at the
    /// moment of a wake, never held by anything already counting down.
    @objc private func remoteSessionsToggled(_ sender: NSButton) {
        preferences.protectRemoteSessions = sender.state == .on
    }

    @objc private func cooldownChanged(_ sender: NSControl) {
        preferences.wakeCooldownSeconds = sender.doubleValue
        cooldownField.doubleValue = preferences.wakeCooldownSeconds
        cooldownStepper.doubleValue = preferences.wakeCooldownSeconds
    }

    @objc private func launchAtLoginToggled(_ sender: NSButton) {
        do {
            try LoginItem.setEnabled(sender.state == .on)
        } catch {
            // Put the checkbox back where the system actually is, then say why.
            sender.state = LoginItem.isEnabled ? .on : .off
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Couldn’t change the login item."
            alert.informativeText = error.localizedDescription
                + "\n\nThis usually means Sleepy is running from an unsigned build "
                + "or from somewhere other than the Applications folder."
            alert.addButton(withTitle: "OK")
            alert.beginSheetModal(for: window!)
        }
    }

    // MARK: - NSWindowDelegate

    /// Committing the field on close catches a typed value the user never
    /// tabbed or returned out of.
    func windowWillClose(_ notification: Notification) {
        window?.makeFirstResponder(nil)
    }
}
