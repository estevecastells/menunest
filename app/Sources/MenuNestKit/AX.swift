import AppKit
import ApplicationServices

/// Small helpers over the Accessibility API. Since macOS 26 the system draws every app's menu bar
/// items itself, so they have no windows of their own: their frames, names and the press that
/// opens them come from each app's `AXExtrasMenuBar`.
public enum AX {
    /// Whether MenuNest may use the Accessibility API (System Settings → Privacy & Security →
    /// Accessibility). Posting synthetic mouse events needs the same switch.
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Ask macOS to show its Accessibility prompt (once; later it only opens nothing).
    public static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// An app that doesn't answer within this time is skipped, so one hung app can't stall
    /// MenuNest. (The system default is 6 s.)
    static let messagingTimeout: Float = 0.25

    static func application(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        return app
    }

    static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let s = value(element, attribute) as? String, !s.isEmpty else { return nil }
        return s
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    /// Global screen coordinates, top-left origin.
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), let s = value(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        // swiftlint:disable force_cast
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        // swiftlint:enable force_cast
        return CGRect(origin: point, size: size)
    }

    /// The app's menu bar items (its "extras"), left to right as the system reports them.
    public static func extrasMenuBarItems(_ pid: pid_t) -> [AXUIElement]? {
        guard let bar = value(application(pid), "AXExtrasMenuBar") else { return nil }
        guard CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        // swiftlint:disable:next force_cast
        return children(bar as! AXUIElement)
    }

    @discardableResult
    static func pid(_ element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }
}
