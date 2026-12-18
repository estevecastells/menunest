import AppKit
import ApplicationServices

/// What MenuBarAgent, the process that draws the menu bar since macOS 26, says it draws.
///
/// Its accessibility tree lists every item, also the ones macOS put in its overflow (behind the
/// » button, which items that don't fit beside the notch go into). Those aren't in their app's
/// own `AXExtrasMenuBar`, so this is the only way to see them.
public enum MenuBarAgent {
    public static let bundleID = "com.apple.MenuBarAgent"

    public struct Drawn: @unchecked Sendable {
        /// The process that owns the item.
        public var pid: pid_t
        public var frame: CGRect
        let element: AXUIElement
    }

    /// The items in the menu bar of the current space (MenuBarAgent keeps one window per space,
    /// each listing the same items), left to right. Empty before macOS 26. Call off the main
    /// thread.
    public static func drawn() -> [Drawn] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return [] }
        let agentPID = agent.processIdentifier
        let app = AXUIElementCreateApplication(agentPID)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let windows = AX.value(app, kAXWindowsAttribute) as? [AXUIElement], let window = windows.first else { return [] }
        return AX.children(window).compactMap { child -> Drawn? in
            guard let owner = ownerPID(child, agent: agentPID), let frame = AX.frame(child), frame.width > 0 else { return nil }
            return Drawn(pid: owner, frame: frame, element: child)
        }
        .sorted { $0.frame.minX < $1.frame.minX }
    }

    /// The overflow's » button, when there is one.
    public static func overflowButtonFrame() -> CGRect? {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let window = (AX.value(app, kAXWindowsAttribute) as? [AXUIElement])?.first else { return nil }
        let button = AX.children(window).first { AX.string($0, kAXIdentifierAttribute)?.hasPrefix("menu-bar-overflow-indicator") == true }
        return button.flatMap(AX.frame)
    }

    /// An item's element belongs to MenuBarAgent; the app's process shows up a level or two down.
    private static func ownerPID(_ element: AXUIElement, agent: pid_t, depth: Int = 0) -> pid_t? {
        if let pid = AX.pid(element), pid != agent { return pid }
        guard depth < 3 else { return nil }
        for child in AX.children(element) {
            if let pid = ownerPID(child, agent: agent, depth: depth + 1) { return pid }
        }
        return nil
    }
}
