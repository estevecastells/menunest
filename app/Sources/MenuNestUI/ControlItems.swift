import AppKit
import MenuNestKit

/// MenuNest's own menu bar items: one icon per group and one thin line per separator.
///
/// Every item has an autosave name, so macOS keeps its position across launches; ⌘-drag one in
/// the menu bar to move it.
@MainActor
final class ControlItems {
    /// A group icon was clicked: open or close its bar.
    var onGroupClick: (UUID, NSStatusBarButton) -> Void = { _, _ in }
    /// Right-click (or control-click) on any MenuNest item: the app's menu.
    var menuProvider: () -> NSMenu = { NSMenu() }

    private var groups: [UUID: NSStatusItem] = [:]
    private var separators: [UUID: NSStatusItem] = [:]
    private let target = Target()

    static func groupName(_ id: UUID) -> String { OwnName.group(id) }
    static func separatorName(_ id: UUID) -> String { OwnName.separator(id) }

    init(layout: MenuLayout) {
        target.owner = self
        sync(with: layout)
    }

    func button(forGroup id: UUID) -> NSStatusBarButton? { groups[id]?.button }

    func window(forGroup id: UUID) -> NSWindow? { groups[id]?.button?.window }

    func window(forSeparator id: UUID) -> NSWindow? { separators[id]?.button?.window }

    /// Create, update and remove items so there is one per group and separator in the layout.
    func sync(with layout: MenuLayout) {
        let groupIDs = Set(layout.groups.map(\.id))
        for (id, item) in groups where !groupIDs.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            groups[id] = nil
            Self.forget(Self.groupName(id))
        }
        for group in layout.groups {
            let item = groups[group.id] ?? {
                let item = Self.make(name: Self.groupName(group.id), length: NSStatusItem.squareLength)
                if let button = item.button {
                    button.target = target
                    button.action = #selector(Target.clicked(_:))
                    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                    button.identifier = NSUserInterfaceItemIdentifier(group.id.uuidString)
                    button.setAccessibilityIdentifier(Self.groupName(group.id))
                }
                groups[group.id] = item
                return item
            }()
            let image = NSImage(systemSymbolName: group.symbol, accessibilityDescription: group.name)
                ?? NSImage(systemSymbolName: "folder", accessibilityDescription: group.name)
            image?.isTemplate = true
            item.button?.image = image
            item.button?.toolTip = group.name
            item.button?.setAccessibilityLabel(group.name)
        }

        var separatorIDs = Set<UUID>()
        for slot in layout.bar { if case let .separator(id) = slot { separatorIDs.insert(id) } }
        for (id, item) in separators where !separatorIDs.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            separators[id] = nil
            Self.forget(Self.separatorName(id))
        }
        for id in separatorIDs where separators[id] == nil {
            let item = Self.make(name: Self.separatorName(id), length: SeparatorImage.length)
            item.button?.image = SeparatorImage.make()
            item.button?.target = target
            item.button?.action = #selector(Target.separatorClicked(_:))
            item.button?.sendAction(on: [.rightMouseUp, .leftMouseUp])
            item.button?.setAccessibilityLabel("Separator")
            item.button?.setAccessibilityIdentifier(Self.separatorName(id))
            separators[id] = item
        }
    }

    /// Every MenuNest window in the menu bar, to tell them apart from other apps' items.
    var allWindows: [(slot: ControlSlot, window: NSWindow)] {
        var out: [(ControlSlot, NSWindow)] = []
        for (id, item) in groups { if let w = item.button?.window { out.append((.group(id), w)) } }
        for (id, item) in separators { if let w = item.button?.window { out.append((.separator(id), w)) } }
        return out
    }

    private static func make(name: String, length: CGFloat) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: length)
        item.autosaveName = name
        // A removed item is saved as hidden; ours always show.
        item.isVisible = true
        item.behavior = []
        return item
    }

    /// Drop the saved position of an item that's gone for good.
    private static func forget(_ name: String) {
        let defaults = UserDefaults.standard
        for prefix in ["NSStatusItem Preferred Position ", "NSStatusItem Visible ", "NSStatusItem VisibleCC "] {
            defaults.removeObject(forKey: prefix + name)
        }
    }

    fileprivate func clicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu(from: button)
            return
        }
        guard let raw = button.identifier?.rawValue, let id = UUID(uuidString: raw) else { return }
        onGroupClick(id, button)
    }

    fileprivate func showMenu(from button: NSStatusBarButton) {
        let menu = menuProvider()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    /// NSStatusBarButton needs an Objective-C target.
    private final class Target: NSObject {
        weak var owner: ControlItems?

        @MainActor @objc func clicked(_ sender: NSStatusBarButton) {
            owner?.clicked(sender)
        }

        @MainActor @objc func separatorClicked(_ sender: NSStatusBarButton) {
            owner?.showMenu(from: sender)
        }
    }
}

/// Which MenuNest item a window belongs to.
enum ControlSlot: Hashable {
    case group(UUID)
    case separator(UUID)
}

/// The separator's picture: a short vertical line in the menu bar's text colour.
enum SeparatorImage {
    static let length: CGFloat = 9

    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: length, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: rect.midX - 0.75, y: 1, width: 1.5, height: rect.height - 2),
                         xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        // A template image takes the menu bar's colour, light or dark, and dims with it.
        image.isTemplate = true
        image.accessibilityDescription = "Separator"
        return image
    }
}
