// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MenuNest",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MenuNest", targets: ["MenuNest"]),
    ],
    targets: [
        // The engine: the layout, finding other apps' menu bar items, moving and clicking them,
        // capturing their icons. No SwiftUI.
        .target(name: "MenuNestKit"),
        // The control items, the drop-down bar, the layout editor and the app model.
        .target(name: "MenuNestUI", dependencies: ["MenuNestKit"]),
        // The menu bar app.
        .executableTarget(name: "MenuNest", dependencies: ["MenuNestUI", "MenuNestKit"]),
        // Renders the README screenshots from the real views: `swift run RenderScreenshots ../docs/images`.
        .executableTarget(name: "RenderScreenshots", dependencies: ["MenuNestUI", "MenuNestKit"]),
        // Self-checking test runner for the layout and move planning. XCTest isn't available with
        // the Command Line Tools alone, so `swift run KitChecks` works on any setup.
        .executableTarget(name: "KitChecks", dependencies: ["MenuNestKit"]),
    ]
)
