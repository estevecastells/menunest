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

/// Screen bounds and camera-housing areas in AppKit global coordinates (bottom-left origin),
/// mirroring `NSScreen`.
public struct ScreenGeometry: Equatable, Sendable {
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var auxiliaryTopLeftArea: CGRect?
    public var auxiliaryTopRightArea: CGRect?

    public init(
        frame: CGRect,
        visibleFrame: CGRect? = nil,
        auxiliaryTopLeftArea: CGRect? = nil,
        auxiliaryTopRightArea: CGRect? = nil
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.auxiliaryTopLeftArea = auxiliaryTopLeftArea
        self.auxiliaryTopRightArea = auxiliaryTopRightArea
    }

    public init(_ screen: NSScreen) {
        self.init(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea
        )
    }

    /// Screen bounds converted to Core Graphics global coordinates (top-left origin of the primary screen).
    public func cgFrame(primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Index of the screen containing `frame`'s centre (Core Graphics top-left coordinates).
    public static func screenIndex(containingCGFrame frame: CGRect, in screens: [ScreenGeometry]) -> Int? {
        guard !frame.isNull, !frame.isInfinite, frame.minX.isFinite, frame.minY.isFinite,
              frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0,
              let top = screens.first?.frame.maxY else { return nil }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        return screens.firstIndex { $0.cgFrame(primaryTop: top).contains(point) }
    }

    /// Index of the screen containing `point` in AppKit global coordinates (inclusive of top/right edges).
    public static func screenIndex(containingAppKitPoint point: CGPoint, in screens: [ScreenGeometry]) -> Int? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        if let exact = screens.firstIndex(where: { !$0.frame.isNull && !$0.frame.isEmpty && $0.frame.contains(point) }) { return exact }
        return screens.firstIndex {
            !$0.frame.isNull && !$0.frame.isEmpty
                && ($0.frame.minX...$0.frame.maxX).contains(point.x)
                && ($0.frame.minY...$0.frame.maxY).contains(point.y)
        }
    }

    /// Where a drop-down bar of `size` should open in AppKit global coordinates (bottom-left
    /// origin): centred under `anchorFrame` (Core Graphics top-left coordinates) when it lies on
    /// the clicked screen, otherwise centred at `mouse.x`, and clamped to the screen's visible
    /// frame.
    public static func panelOrigin(
        size: CGSize,
        anchorFrame: CGRect?,
        mouse: CGPoint,
        menuBarBottom: CGFloat,
        in screens: [ScreenGeometry],
        screenIndex: Int?,
        margin: CGFloat = 6
    ) -> CGPoint {
        let centerX: CGFloat
        if let anchorFrame, let screenIndex,
           Self.screenIndex(containingCGFrame: anchorFrame, in: screens) == screenIndex {
            centerX = anchorFrame.midX
        } else {
            centerX = mouse.x
        }
        var x = centerX - size.width / 2
        if let screenIndex, screens.indices.contains(screenIndex) {
            let visible = screens[screenIndex].visibleFrame
            let minX = visible.minX + margin
            let maxX = visible.maxX - size.width - margin
            // Clamp against the right edge first, then the left, so a bar wider than the screen
            // stays anchored at the left margin instead of overflowing onto an adjacent display.
            x = max(minX, min(x, maxX))
        }
        return CGPoint(x: x, y: menuBarBottom - margin - size.height)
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
        reachable(frame, on: NSScreen.screens.map(ScreenGeometry.init))
    }

    /// Pure version of `reachable(_:)` for a given screen layout (primary screen first).
    public static func reachable(_ frame: CGRect, on screens: [ScreenGeometry]) -> Bool {
        guard !frame.isNull, !frame.isInfinite,
              frame.minX.isFinite, frame.minY.isFinite,
              frame.width.isFinite, frame.height.isFinite,
              frame.width > 0, frame.height > 0,
              let top = screens.first?.frame.maxY else { return false }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        for screen in screens {
            // NSScreen is bottom-left based; the menu bar is at the top of the primary screen space.
            let global = screen.cgFrame(primaryTop: top)
            guard global.insetBy(dx: 1, dy: 0).contains(point) else { continue }
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
               !left.isNull, !right.isNull, !left.isEmpty, !right.isEmpty,
               left.maxX < right.minX {
                // Both auxiliary areas are already in global screen coordinates (same X axis as CG).
                // Use strict overlap so an unobscured item flush beside the notch stays reachable.
                if frame.maxX > left.maxX && frame.minX < right.minX { return false }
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
