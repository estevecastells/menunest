import AppKit
import CoreGraphics

/// Synthetic mouse input: the Command-drag that rearranges menu bar items, and plain clicks.
///
/// Since macOS 26 the system draws all menu bar items itself and rearranges them on a Command-drag
/// at the pointer, exactly as when you do it by hand. So these events go in at the HID level and
/// really move the pointer; the pointer is put back where it was afterwards.
public enum Mouse {
    /// Whether macOS lets MenuNest post input events (the Accessibility switch covers it).
    public static var canPost: Bool { CGPreflightPostEventAccess() }

    /// Timing of a drag. Measured on macOS 27 (MenuBarAgent): a drag with an 8-step, 100 ms
    /// movement and no Command key event moved nothing; with the Command key pressed first, a
    /// 300 ms hold before moving, 30 steps carrying their deltas and a pause before the release,
    /// the item moved on the first try.
    static let pressHold: Duration = .milliseconds(300)
    static let dragSteps = 30
    static let stepPause: Duration = .milliseconds(16)
    static let releaseHold: Duration = .milliseconds(250)
    static let commandKey: CGKeyCode = 0x37

    private static func post(_ type: CGEventType, at point: CGPoint, from last: CGPoint? = nil, flags: CGEventFlags = [], source: CGEventSource?) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { return }
        event.flags = flags
        if let last {
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64((point.x - last.x).rounded()))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64((point.y - last.y).rounded()))
        }
        event.post(tap: .cghidEventTap)
    }

    private static func command(_ down: Bool, source: CGEventSource?) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: commandKey, keyDown: down) else { return }
        event.flags = down ? .maskCommand : []
        event.post(tap: .cghidEventTap)
    }

    /// The pointer's position, global top-left coordinates.
    public static var location: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Command-drag from `start` to `end`, then put the pointer back.
    public static func commandDrag(from start: CGPoint, to end: CGPoint) async {
        let source = CGEventSource(stateID: .hidSystemState)
        // Let the pointer's real movement not fight the synthetic one.
        source?.localEventsSuppressionInterval = 0
        let saved = location
        post(.mouseMoved, at: start, source: source)
        try? await Task.sleep(for: .milliseconds(80))
        command(true, source: source)
        try? await Task.sleep(for: .milliseconds(80))
        post(.leftMouseDown, at: start, flags: .maskCommand, source: source)
        try? await Task.sleep(for: pressHold)
        var last = start
        for step in 1...dragSteps {
            let t = CGFloat(step) / CGFloat(dragSteps)
            let p = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            post(.leftMouseDragged, at: p, from: last, flags: .maskCommand, source: source)
            last = p
            try? await Task.sleep(for: stepPause)
        }
        try? await Task.sleep(for: releaseHold)
        post(.leftMouseUp, at: end, flags: .maskCommand, source: source)
        try? await Task.sleep(for: .milliseconds(80))
        command(false, source: source)
        restore(saved)
    }

    /// A plain click at `point`, then put the pointer back.
    public static func click(at point: CGPoint) async {
        let source = CGEventSource(stateID: .hidSystemState)
        let saved = location
        post(.mouseMoved, at: point, source: source)
        try? await Task.sleep(for: .milliseconds(15))
        post(.leftMouseDown, at: point, source: source)
        try? await Task.sleep(for: .milliseconds(40))
        post(.leftMouseUp, at: point, source: source)
        _ = saved
    }

    private static func restore(_ point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
