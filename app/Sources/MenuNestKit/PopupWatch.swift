import AppKit
import CoreGraphics

/// Tells when the menu, popover, panel or window an item opened has closed again, by watching
/// the windows its app shows. Window owners and levels need no permission.
public enum PopupWatch {
    /// The app's on-screen windows. Most items open a menu or panel above normal windows, but
    /// some (Google Drive) open a window at the normal level, so every level counts.
    public static func windows(of pid: pid_t) -> Set<CGWindowID> {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var out = Set<CGWindowID>()
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  let layer = w[kCGWindowLayer as String] as? Int, layer >= 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { continue }
            out.insert(id)
        }
        return out
    }

    /// How long an item gets to open something before MenuNest stops waiting for it.
    static let openTimeout: Duration = .milliseconds(2500)
    /// If nothing opened (an item that only toggles something, or opens a normal window), keep
    /// the items shown this much longer, so the click is visibly answered.
    static let nothingOpenedLinger: Duration = .milliseconds(1200)
    static let poll: Duration = .milliseconds(100)

    /// Returns once what the press opened has closed, or soon after the press if nothing opened.
    public static func waitUntilClosed(pid: pid_t, before: Set<CGWindowID>) async {
        let clock = ContinuousClock()
        let start = clock.now
        var opened = Set<CGWindowID>()
        while clock.now - start < openTimeout {
            try? await Task.sleep(for: poll)
            if Task.isCancelled { return }
            opened = windows(of: pid).subtracting(before)
            if !opened.isEmpty { break }
        }
        if opened.isEmpty {
            try? await Task.sleep(for: nothingOpenedLinger)
            return
        }
        // Wait while any of them is still up. A menu that stays open for an hour is fine.
        while !Task.isCancelled {
            try? await Task.sleep(for: poll)
            if windows(of: pid).isDisjoint(with: opened) { break }
        }
        // Let the closing animation finish before the item moves away.
        try? await Task.sleep(for: .milliseconds(150))
    }
}
