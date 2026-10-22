import AppKit
import SleeppyCore

/// The adjusters under "For 2 h 00 min" in the Keep Awake submenu: hours and
/// minutes, each with a + and a − either side of it.
///
/// A view inside the menu rather than a sheet or the Preferences window, so a
/// length can be set and started in one visit: a button in a menu item's view
/// takes clicks without ending the menu's tracking, which no plain menu item
/// can do. The buttons repeat while held, and scrolling over either field moves
/// it, so two hours to five is one flick rather than three trips into a
/// submenu.
///
/// What a press does to the length is `KeepAwakeDuration`'s business, and
/// tested there; this only lays out the controls and reports the result.
final class KeepAwakeDurationView: NSView {
    private(set) var duration: KeepAwakeDuration
    /// Every press that changes the length, as it happens — the item above
    /// follows it while the menu is still open.
    var onChange: ((KeepAwakeDuration) -> Void)?

    private let hoursField = Adjuster(widestValue: "24 h", less: "An hour less", more: "An hour more")
    private let minutesField = Adjuster(
        widestValue: "00 min", less: "5 minutes less", more: "5 minutes more")

    /// Lines the first button up under the titles of the items above, past the
    /// column their ticks sit in.
    private static let leadingInset: CGFloat = 22
    private static let height: CGFloat = 28

    init(duration: KeepAwakeDuration) {
        self.duration = duration
        super.init(frame: .zero)

        hoursField.onStep = { [weak self] steps in
            self?.step { $0.addingHours(steps) }
        }
        minutesField.onStep = { [weak self] steps in
            self?.step { $0.steppingMinutes(by: steps) }
        }

        let row = NSStackView(views: [hoursField, minutesField])
        row.orientation = .horizontal
        row.spacing = 14
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leadingInset),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        // A menu sizes a view item from its frame, not from its constraints.
        let width = Self.leadingInset + row.fittingSize.width + 16
        setFrameSize(NSSize(width: width, height: Self.height))
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func step(_ change: (KeepAwakeDuration) -> KeepAwakeDuration) {
        let next = change(duration)
        guard next != duration else { return }
        duration = next
        update()
        onChange?(next)
    }

    private func update() {
        hoursField.value = "\(duration.hours) h"
        minutesField.value = String(format: "%02d min", duration.minutesPastTheHour)
        // Greyed out at either end rather than left to do nothing, so the
        // limit is visible before it is pressed against.
        hoursField.canDecrease = duration.addingHours(-1) != duration
        hoursField.canIncrease = duration.addingHours(1) != duration
        minutesField.canDecrease = duration.steppingMinutes(by: -1) != duration
        minutesField.canIncrease = duration.steppingMinutes(by: 1) != duration
    }
}

/// One field: + value −, with the scroll wheel working anywhere over it.
private final class Adjuster: NSView {
    /// Steps asked for: positive for more, negative for less.
    var onStep: ((Int) -> Void)?

    var value: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    var canDecrease: Bool {
        get { minus.isEnabled }
        set { minus.isEnabled = newValue }
    }

    var canIncrease: Bool {
        get { plus.isEnabled }
        set { plus.isEnabled = newValue }
    }

    private let minus: NSButton
    private let plus: NSButton
    private let label = NSTextField(labelWithString: "")

    /// Trackpad travel per step. A trackpad sends a stream of small deltas
    /// where a wheel sends one per notch, and taken one step each, a swipe
    /// would run the field from end to end.
    private static let pointsPerStep: CGFloat = 12
    private var scrolled: CGFloat = 0

    init(widestValue: String, less: String, more: String) {
        minus = Self.button(symbol: "minus.circle", description: less)
        plus = Self.button(symbol: "plus.circle", description: more)
        super.init(frame: .zero)

        minus.target = self
        minus.action = #selector(decrease)
        plus.target = self
        plus.action = #selector(increase)

        // Monospaced digits and a fixed width, so the − does not move out
        // from under a finger holding it as "10 h" becomes "9 h".
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        label.alignment = .center
        let widest = (widestValue as NSString).size(withAttributes: [.font: label.font!])

        let row = NSStackView(views: [plus, label, minus])
        row.orientation = .horizontal
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            label.widthAnchor.constraint(equalToConstant: ceil(widest.width) + 4),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func button(symbol: String, description: String) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        let button = NSButton(image: image ?? NSImage(), target: nil, action: nil)
        button.isBordered = false
        button.toolTip = description
        // Held down, it keeps going: a pause long enough that one click is
        // one step, then quick enough to cross a day of hours in two seconds.
        button.isContinuous = true
        button.setPeriodicDelay(0.4, interval: 0.08)
        return button
    }

    @objc private func decrease() {
        onStep?(-1)
    }

    @objc private func increase() {
        onStep?(1)
    }

    override func scrollWheel(with event: NSEvent) {
        // The coast after a flick is left out: it carries on for a second
        // after the fingers have left, and the field would keep going after
        // somebody had stopped on the number they wanted.
        guard event.momentumPhase.isEmpty else { return }

        // Up is more, the way the hand moves, whichever way the system has
        // been told to scroll the page under it.
        var delta = event.scrollingDeltaY
        if event.isDirectionInvertedFromDevice { delta = -delta }

        guard event.hasPreciseScrollingDeltas else {
            if delta != 0 { onStep?(delta > 0 ? 1 : -1) }
            return
        }
        if event.phase == .began { scrolled = 0 }
        scrolled += delta
        let steps = Int(scrolled / Self.pointsPerStep)
        guard steps != 0 else { return }
        scrolled -= CGFloat(steps) * Self.pointsPerStep
        onStep?(steps)
    }
}
