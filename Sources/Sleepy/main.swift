import AppKit

let application = NSApplication.shared

// LSUIElement in Info.plist covers the packaged app; setting it here too keeps
// `swift run` from bouncing a Dock icon during development.
application.setActivationPolicy(.accessory)

let delegate = AppDelegate()
application.delegate = delegate
application.run()
