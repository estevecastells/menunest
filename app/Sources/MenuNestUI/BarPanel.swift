import AppKit
import MenuNestKit
import SwiftUI

/// One cell of a group's drop-down bar.
public struct BarCell: Identifiable, Equatable {
    public enum Kind: Equatable {
        case item(ItemID, image: NSImage?, name: String)
        case separator
    }

    public var id: String
    public var kind: Kind

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

/// The bar that drops down below a group's icon, with the group's items side by side, in one
/// row or more.
@MainActor
final class BarPanel {
    /// An item in the bar was clicked: open it.
    var onClick: (ItemID) -> Void = { _ in }
    /// The bar closed, by a click elsewhere, Escape, or a second click on the group's icon.
    var onClose: () -> Void = {}

    private(set) var openGroup: UUID?
    private var panel: Panel?
    private var monitors: [Any] = []

    var isOpen: Bool { panel?.isVisible == true }

    /// `anchorX` is the group icon's centre in global top-left coordinates when known; otherwise
    /// the bar opens at the pointer, which is on the icon just clicked.
    func show(group: ItemGroup, rows: [[BarCell]], anchorX: CGFloat?, under button: NSStatusBarButton) {
        close(notify: false)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        // AppKit coordinates (bottom-left origin) for the panel.
        let centerX = anchorX.map { $0 } ?? mouse.x
        let menuBarBottom = (screen?.frame.maxY ?? mouse.y) - NSStatusBar.system.thickness - Self.menuBarExtra(screen)
        let anchor = NSRect(x: centerX - 10, y: menuBarBottom, width: 20, height: 0)

        let host = NSHostingView(rootView: BarView(name: group.name, rows: rows) { [weak self] id in
            self?.close(notify: true)
            self?.onClick(id)
        })
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize

        let panel = Panel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .menu
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        panel.contentView = effect

        // Centred under the icon, just below the menu bar, kept on the screen.
        var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - 6 - size.height)
        if let visible = screen?.frame {
            origin.x = min(max(origin.x, visible.minX + 6), visible.maxX - size.width - 6)
        }
        panel.setFrameOrigin(origin)
        _ = button
        panel.orderFrontRegardless()
        self.panel = panel
        openGroup = group.id

        // Close on a click anywhere else, or on Escape.
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(notify: true) }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { self?.close(notify: true); return nil }
            return event
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { MainActor.assumeIsolated { self?.close(notify: true) } }
        } as Any)
    }

    /// Screens with a camera housing have a taller menu bar than `NSStatusBar.thickness`.
    static func menuBarExtra(_ screen: NSScreen?) -> CGFloat {
        guard let screen else { return 0 }
        return max(0, screen.safeAreaInsets.top - NSStatusBar.system.thickness)
    }

    func close(notify: Bool = true) {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        let wasOpen = panel != nil
        panel?.orderOut(nil)
        panel = nil
        openGroup = nil
        if wasOpen && notify { onClose() }
    }

    /// Clicks go straight to the cells, without making MenuNest the active app.
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
}

struct BarView: View {
    let name: String
    /// The rows, top to bottom, with a line between them.
    let rows: [[BarCell]]
    let click: (ItemID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text("Nothing in \(name) yet. Right-click a MenuNest icon and choose Edit Layout to add items.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { n, row in
                if n > 0 {
                    Divider().padding(.vertical, 3)
                }
                HStack(spacing: 2) {
                    ForEach(row) { cell in
                        switch cell.kind {
                        case let .item(id, image, name):
                            BarItemButton(image: image, name: name) { click(id) }
                        case .separator:
                            Rectangle()
                                .fill(.separator)
                                .frame(width: 1, height: 18)
                                .padding(.horizontal, 5)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .fixedSize()
    }
}

private struct BarItemButton: View {
    let image: NSImage?
    let name: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .renderingMode(image.isTemplate ? .template : .original)
                        .interpolation(.high)
                        .foregroundStyle(.primary)
                        .frame(height: 22)
                } else {
                    Text(name).font(.callout).lineLimit(1).frame(height: 22)
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Color.primary.opacity(0.12) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityLabel(name)
    }
}
