import AppKit
import CoreGraphics

/// Another app's menu bar item as it is right now.
public struct MenuBarItem: Equatable, Identifiable, Sendable {
    /// Stable across launches; what the layout stores.
    public var id: ItemID
    /// The process that draws the item (its app, or a system agent for Apple's own items).
    public var pid: pid_t
    /// The item's window, when it has its own one; 0 when the system draws it for the app.
    public var windowID: CGWindowID
    /// Global screen coordinates, top-left origin (Core Graphics), as the item is laid out now.
    /// Hidden items sit far to the left, off the screen.
    public var frame: CGRect
    /// A readable name for the layout editor: the app's name, plus the item's own when an app has several.
    public var displayName: String
    /// Apple's clock and Control Center can't move, and some items refuse to.
    public var isMovable: Bool

    public init(id: ItemID, pid: pid_t, windowID: CGWindowID, frame: CGRect, displayName: String, isMovable: Bool = true) {
        self.id = id
        self.pid = pid
        self.windowID = windowID
        self.frame = frame
        self.displayName = displayName
        self.isMovable = isMovable
    }

    /// The owning app's icon, for when the item's own picture can't be captured.
    @MainActor
    public var appIcon: NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id.bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
}
