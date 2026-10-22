# Third-party software

Sleeppy bundles no third-party code. `Package.swift` declares no package
dependencies, and the app is a single executable built from this repository's
own sources, with its `Info.plist` and its icon. Nothing is downloaded at
runtime.

## Bundled in the app

Nothing from outside this repository. The icon is drawn by
[`scripts/make_icon.swift`](scripts/make_icon.swift), which is part of it.

## Provided by macOS

Linked from the system at runtime and not redistributed:

- AppKit, Foundation, CoreFoundation, CoreGraphics, QuartzCore, IOKit and
  ServiceManagement.
- The Swift runtime and its overlays in `/usr/lib/swift`, which ship with
  macOS 13 and later.
- The two SF Symbols the menu bar shows, `moon.zzz.fill` and
  `cup.and.saucer.fill`, drawn by the system from its own symbol set.

## Used to build it

Xcode or the Swift command line tools. Neither ends up in the app.
