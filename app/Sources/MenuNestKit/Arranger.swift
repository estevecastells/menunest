import AppKit

/// A menu bar slot as it physically is: another app's item, or one of MenuNest's own items
/// (named by the identifier ControlItems gives them).
public enum Physical: Hashable, Sendable, CustomStringConvertible {
    case item(ItemID)
    case own(String)

    public var description: String {
        switch self {
        case let .item(id): id.description
        case let .own(name): name
        }
    }
}

/// MenuNest's identifiers for its own menu bar items.
public enum OwnName {
    public static func group(_ id: UUID) -> String { "MenuNest.Group.\(id.uuidString)" }
    public static func separator(_ id: UUID) -> String { "MenuNest.Separator.\(id.uuidString)" }
}

extension MenuLayout {
    /// The menu bar left to right as this layout wants it. Nested items aren't in it: they are
    /// hidden, and only their bar shows them.
    public var physicalOrder: [Physical] {
        var out: [Physical] = []
        for slot in bar {
            switch slot {
            case let .item(id): out.append(.item(id))
            case let .group(id): out.append(.own(OwnName.group(id)))
            case let .separator(id): out.append(.own(OwnName.separator(id)))
            }
        }
        return out
    }
}

/// Moves menu bar items until their order matches a layout.
///
/// Only items on the screen can be dragged: ones under the notch or in macOS's overflow are
/// reported as out of reach.
public final class Arranger: @unchecked Sendable {
    public struct Report: Sendable {
        public var moved = 0
        public var failed: [String] = []
        public var unreachable: [String] = []
    }

    let scanner: Scanner
    /// Attempts per move before giving up on it.
    static let attempts = 3

    public init(scanner: Scanner) {
        self.scanner = scanner
    }

    /// The menu bar's current order, from a scan.
    public static func physical(_ found: [FoundItem]) -> [(Physical, FoundItem)] {
        found.map { f in (f.ownIdentifier.map(Physical.own) ?? .item(f.item.id), f) }
    }

    /// Where an item can be grabbed: on a screen, not under the camera housing (the notch).
    public static func reachable(_ frame: CGRect) -> Bool {
        let point = CGPoint(x: frame.midX, y: frame.midY)
        for screen in NSScreen.screens {
            let f = screen.frame
            // NSScreen is bottom-left based; the menu bar is at the top of the primary screen space.
            let top = NSScreen.screens.first?.frame.maxY ?? f.maxY
            let global = CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height)
            guard global.insetBy(dx: 1, dy: 0).contains(point) else { continue }
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                // The notch is the gap between the two areas beside it.
                let notch = (f.minX + left.maxX)...(f.minX + right.minX)
                if notch.overlaps(frame.minX...frame.maxX) { return false }
            }
            return true
        }
        return false
    }

    /// Apply `wanted` (left to right). Rescans before each move, because every move shifts the
    /// others. Returns what happened; never throws.
    public func arrange(to wanted: [Physical], progress: @escaping @Sendable (String) -> Void) async -> Report {
        var report = Report()
        let wantedSet = Set(wanted)
        // Only what MenuBarAgent draws: hidden apps still list their items, at made-up places.
        var found = Self.physical(scanner.scan().filter(\.isDrawn))
        let plan = MovePlan.moves(from: found.map(\.0).filter { k in found.first { $0.0 == k }?.1.item.isMovable ?? false },
                                  to: wanted)
        log("arrange: \(plan.count) moves planned")
        for (n, move) in plan.enumerated() {
            progress("Moving \(n + 1) of \(plan.count)…")
            var done = false
            for attempt in 1...Self.attempts {
                guard let item = found.first(where: { $0.0 == move.item })?.1 else { break }
                let anchorKey: Physical
                let leftOf: Bool
                switch move {
                case let .leftOf(_, a): anchorKey = a; leftOf = true
                case let .rightOf(_, a): anchorKey = a; leftOf = false
                }
                guard let anchor = found.first(where: { $0.0 == anchorKey })?.1 else { break }
                let from = item.item.frame, to = anchor.item.frame
                guard Self.reachable(from), Self.reachable(to) else {
                    report.unreachable.append(item.item.displayName)
                    log("arrange: \(move.item) or \(anchorKey) is off the screen or under the notch")
                    break
                }
                // Drop on the anchor's near edge: its left quarter to land before it, its right
                // quarter to land after it. Further in on a retry, in case the first try fell short.
                let inset = min(to.width / 2 - 1, to.width / 4 * CGFloat(attempt))
                let target = CGPoint(x: leftOf ? to.minX + inset : to.maxX - inset, y: to.midY)
                await Mouse.commandDrag(from: CGPoint(x: from.midX, y: from.midY), to: target)
                // MenuBarAgent takes a moment to settle a drop.
                try? await Task.sleep(for: .milliseconds(600))
                found = Self.physical(scanner.scan().filter(\.isDrawn))
                if Self.satisfied(move, in: found.map(\.0).filter(wantedSet.contains)) {
                    done = true
                    report.moved += 1
                    break
                }
                log("arrange: \(move) not done after attempt \(attempt)")
            }
            if !done, let name = found.first(where: { $0.0 == move.item })?.1.item.displayName,
               !report.unreachable.contains(name) {
                report.failed.append(name)
            }
        }
        log("arrange: \(report.moved) moved, \(report.failed.count) failed, \(report.unreachable.count) unreachable")
        return report
    }

    static func satisfied(_ move: MovePlan.Move<Physical>, in order: [Physical]) -> Bool {
        switch move {
        case let .leftOf(item, anchor):
            guard let i = order.firstIndex(of: item), let a = order.firstIndex(of: anchor) else { return false }
            return i == a - 1
        case let .rightOf(item, anchor):
            guard let i = order.firstIndex(of: item), let a = order.firstIndex(of: anchor) else { return false }
            return i == a + 1
        }
    }
}
