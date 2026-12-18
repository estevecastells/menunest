import AppKit
import ApplicationServices

/// A menu bar item found by a scan, with the accessibility element that opens it.
public struct FoundItem: @unchecked Sendable {
    public var item: MenuBarItem
    /// MenuNest's own items carry the identifier set in ControlItems; nil for other apps' items.
    public var ownIdentifier: String?
    /// In macOS's overflow, behind the » button: listed by MenuBarAgent only, and not pressable
    /// until there is room for it beside the notch.
    public var inOverflow = false
    /// MenuBarAgent draws it. An app MenuNest hides still lists its items, at made-up places.
    public var isDrawn = true
    let element: AXUIElement
    /// MenuBarAgent's element for the item. Since macOS 26 the place an app reports for its item
    /// can be off by a few points from where it is drawn; MenuBarAgent's is the true one.
    var drawnElement: AXUIElement?

    /// Where the item is now, asked again (it moves when others show or hide).
    public func currentFrame() -> CGRect? { AX.frame(drawnElement ?? element) }
}

/// Finds every app's menu bar items through the Accessibility API.
///
/// Each running app is asked for its `AXExtrasMenuBar`. Most apps have none; those are asked
/// again only after `missRetry`, because asking ~100 processes on every scan costs time.
public final class Scanner: @unchecked Sendable {
    /// MenuNest's own process, to tell its items apart.
    let ownPID = getpid()
    private let lock = NSLock()
    private var misses: [pid_t: Date] = [:]
    static let missRetry: TimeInterval = 60

    /// Apple's items (Control Center's modules, the clock, input sources…) are system items:
    /// macOS keeps them in place and MenuNest can't hide them.
    static func isMovable(bundleID: String) -> Bool {
        !bundleID.hasPrefix("com.apple.")
    }

    public init() {}

    /// Forget which apps had no items, e.g. after an app launched.
    public func resetMisses() {
        lock.withLock { misses.removeAll() }
    }

    /// Every item in the menu bar, left to right. Runs the per-app questions in parallel; call it
    /// off the main thread.
    public func scan() -> [FoundItem] {
        let now = Date()
        let apps = NSWorkspace.shared.runningApplications.filter { app in
            guard !app.isTerminated, app.processIdentifier > 0 else { return false }
            let missedAt = lock.withLock { misses[app.processIdentifier] }
            return missedAt.map { now.timeIntervalSince($0) > Self.missRetry } ?? true
        }
        var results = [[FoundItem]?](repeating: nil, count: apps.count)
        let resultsLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let found = items(of: apps[i])
            resultsLock.withLock { results[i] = found }
        }
        var all: [FoundItem] = []
        for (i, found) in results.enumerated() {
            if let found, !found.isEmpty {
                all.append(contentsOf: found)
            } else {
                lock.withLock { misses[apps[i].processIdentifier] = now }
            }
        }
        let drawn = MenuBarAgent.drawn()
        Self.markDrawn(&all, drawn: drawn)
        all.append(contentsOf: overflowed(drawn, besides: Set(all.map(\.item.pid))))
        // Prune misses for processes that are gone.
        let alive = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        lock.withLock { misses = misses.filter { alive.contains($0.key) } }
        return all.sorted { $0.item.frame.minX < $1.item.frame.minX }
    }

    /// Items MenuBarAgent draws for apps that listed none themselves: the ones in the overflow.
    /// Match items to what MenuBarAgent draws: an app's items and its drawn items, both from
    /// left to right, pair up in order, and a paired item takes the drawn place. Items left over
    /// aren't drawn. Before macOS 26 there is no MenuBarAgent: whatever the apps list is drawn.
    static func markDrawn(_ items: inout [FoundItem], drawn: [MenuBarAgent.Drawn]) {
        guard !drawn.isEmpty else { return }
        let drawnByPID = Dictionary(grouping: drawn, by: \.pid).mapValues { $0.sorted { $0.frame.minX < $1.frame.minX } }
        let indicesByPID = Dictionary(grouping: items.indices, by: { items[$0].item.pid })
        for (pid, indices) in indicesByPID {
            let shown = drawnByPID[pid] ?? []
            let ordered = indices.sorted { items[$0].item.frame.minX < items[$1].item.frame.minX }
            for (n, i) in ordered.enumerated() {
                guard n < shown.count else {
                    items[i].isDrawn = false
                    continue
                }
                items[i].isDrawn = true
                // MenuBarAgent's frame is the whole bar's height; the app's is the icon's.
                let app = items[i].item.frame
                items[i].item.frame = CGRect(x: shown[n].frame.minX, y: app.minY, width: shown[n].frame.width, height: app.height)
                items[i].drawnElement = shown[n].element
            }
        }
    }

    private func overflowed(_ drawn: [MenuBarAgent.Drawn], besides found: Set<pid_t>) -> [FoundItem] {
        let byApp = Dictionary(grouping: drawn.filter { !found.contains($0.pid) && $0.pid != ownPID }, by: \.pid)
        return byApp.flatMap { pid, drawn -> [FoundItem] in
            guard let app = NSRunningApplication(processIdentifier: pid), let bundleID = app.bundleIdentifier,
                  Self.isMovable(bundleID: bundleID) else { return [] }
            let name = app.localizedName ?? bundleID
            return drawn.enumerated().map { index, d in
                let item = MenuBarItem(id: ItemID(bundleID: bundleID, name: drawn.count == 1 ? "" : "#\(index)"), pid: pid,
                                       windowID: 0, frame: d.frame, displayName: name, isMovable: true)
                return FoundItem(item: item, ownIdentifier: nil, inOverflow: true, element: d.element)
            }
        }
    }

    /// The items of one app's processes, left to right, asked right away.
    public func items(ofApp bundleID: String) -> [FoundItem] {
        var found = NSWorkspace.shared.runningApplications
            .filter { $0.bundleIdentifier == bundleID && !$0.isTerminated }
            .flatMap { items(of: $0) ?? [] }
            .sorted { $0.item.frame.minX < $1.item.frame.minX }
        Self.markDrawn(&found, drawn: MenuBarAgent.drawn())
        return found
    }

    private func items(of app: NSRunningApplication) -> [FoundItem]? {
        let pid = app.processIdentifier
        guard let elements = AX.extrasMenuBarItems(pid), !elements.isEmpty else { return nil }
        let bundleID = app.bundleIdentifier ?? app.executableURL?.lastPathComponent ?? "pid-\(pid)"
        let appName = app.localizedName ?? bundleID

        struct Raw { var element: AXUIElement; var identifier: String?; var label: String?; var frame: CGRect }
        let raws: [Raw] = elements.compactMap { e in
            guard let frame = AX.frame(e), frame.width > 0 else { return nil }
            let label = AX.string(e, kAXDescriptionAttribute) ?? AX.string(e, kAXTitleAttribute) ?? AX.string(e, kAXHelpAttribute)
            return Raw(element: e, identifier: AX.string(e, kAXIdentifierAttribute), label: label, frame: frame)
        }
        // A name that stays the same across launches: the identifier when the app sets one, else
        // nothing for an app's only item, else its label when no sibling shares it, else its place.
        let labelCounts = Dictionary(raws.compactMap(\.label).map { ($0, 1) }, uniquingKeysWith: +)
        return raws.enumerated().map { index, raw in
            let name: String
            if let id = raw.identifier {
                name = id
            } else if raws.count == 1 {
                name = ""
            } else if let label = raw.label, labelCounts[label] == 1 {
                name = label
            } else {
                name = "#\(index)"
            }
            let own = pid == ownPID ? raw.identifier : nil
            let display: String
            if raws.count == 1 || raw.label == nil {
                display = appName
            } else {
                display = "\(appName): \(raw.label!)"
            }
            let item = MenuBarItem(
                id: ItemID(bundleID: bundleID, name: name), pid: pid, windowID: 0, frame: raw.frame,
                displayName: display, isMovable: Self.isMovable(bundleID: bundleID))
            return FoundItem(item: item, ownIdentifier: own, element: raw.element)
        }
    }
}
