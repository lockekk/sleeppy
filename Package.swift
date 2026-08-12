// swift-tools-version: 5.9
import PackageDescription

// Sleeppy is split in two so the interesting part can be tested without a
// running NSApplication: SleeppyCore holds the state machine and the system
// interfaces it talks to, Sleeppy is the AppKit shell that drives it.
let package = Package(
    name: "Sleeppy",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SleeppyCore"),
        .executableTarget(
            name: "Sleeppy",
            dependencies: ["SleeppyCore"]
        ),
        .testTarget(
            name: "SleeppyCoreTests",
            dependencies: ["SleeppyCore"]
        ),
    ]
)
