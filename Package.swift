// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "focus",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "FocusCore", targets: ["FocusCore"]),
        .executable(name: "focus-helper", targets: ["focus-helper"]),
        .executable(name: "Focus", targets: ["Focus"]),
    ],
    targets: [
        // All logic: config, schedule, hosts file, install, and the rules the app follows.
        .target(name: "FocusCore"),
        // The root helper: launchd runs it every minute; the app runs it via the admin prompt.
        .executableTarget(name: "focus-helper", dependencies: ["FocusCore"]),
        // The menu-bar app (AppKit windows and menus only).
        .executableTarget(name: "Focus", dependencies: ["FocusCore"]),
        .testTarget(name: "FocusCoreTests", dependencies: ["FocusCore"]),
    ]
)
