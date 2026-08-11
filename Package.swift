// swift-tools-version: 5.9
import PackageDescription

// Sleepy is split in two so the interesting part can be tested without a
// running NSApplication: SleepyCore holds the state machine and the system
// interfaces it talks to, Sleepy is the AppKit shell that drives it.
let package = Package(
    name: "Sleepy",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SleepyCore"),
        .executableTarget(
            name: "Sleepy",
            dependencies: ["SleepyCore"]
        ),
        .testTarget(
            name: "SleepyCoreTests",
            dependencies: ["SleepyCore"]
        ),
    ]
)
