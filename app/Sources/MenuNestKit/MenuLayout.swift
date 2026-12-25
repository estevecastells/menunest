import Foundation

/// Another app's menu bar item, as the layout remembers it across launches: the owning app's
/// bundle identifier and a name that tells its items apart (the item's accessibility identifier,
/// title or description; empty when the app has a single item).
public struct ItemID: Hashable, Codable, Sendable, CustomStringConvertible {
    public var bundleID: String
    public var name: String

    public init(bundleID: String, name: String = "") {
        self.bundleID = bundleID
        self.name = name
    }

    public var description: String { name.isEmpty ? bundleID : "\(bundleID) \"\(name)\"" }
}

/// One slot in the menu bar, left to right: another app's item, one of MenuNest's group icons,
/// or a separator line.
public enum BarSlot: Hashable, Codable, Sendable {
    case item(ItemID)
    case group(UUID)
    case separator(UUID)
}

/// One slot in a group's drop-down bar: an item, a separator line between items, or a row
/// break, after which the bar goes on in a new row below a line.
public enum GroupSlot: Hashable, Codable, Sendable {
    case item(ItemID)
    case separator(UUID)
    case rowBreak(UUID)

    public var item: ItemID? {
        if case let .item(id) = self { return id }
        return nil
    }

    /// A separator or a row break.
    public var isDivider: Bool { item == nil }
}

/// A MenuNest icon in the menu bar. Clicking it opens a bar below with the items nested in it.
public struct ItemGroup: Hashable, Codable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// SF Symbol for the group's menu bar icon.
    public var symbol: String
    public var slots: [GroupSlot]

    public init(id: UUID = UUID(), name: String, symbol: String = "folder", slots: [GroupSlot] = []) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.slots = slots
    }

    public var items: [ItemID] { slots.compactMap(\.item) }

    /// The group's bar, row by row: row breaks start a new row, and separators at either end of
    /// a row and empty rows are left out.
    public var rows: [[GroupSlot]] {
        var rows: [[GroupSlot]] = [[]]
        for slot in slots {
            if case .rowBreak = slot { rows.append([]) } else { rows[rows.count - 1].append(slot) }
        }
        return rows
            .map { MenuLayout.trimmedSeparators($0) { if case .separator = $0 { true } else { false } } }
            .filter { !$0.isEmpty }
    }
}

/// Where everything goes: the menu bar, left to right, and the groups' contents. Items the layout
/// doesn't know yet are added by `adopt(_:)`.
public struct MenuLayout: Hashable, Codable, Sendable {
    public var bar: [BarSlot]
    public var groups: [ItemGroup]
    /// Where new items go: a group's id, or nil for the menu bar.
    public var newItemsGroup: UUID?

    public init(bar: [BarSlot] = [], groups: [ItemGroup] = [], newItemsGroup: UUID? = nil) {
        self.bar = bar
        self.groups = groups
        self.newItemsGroup = newItemsGroup
    }

    /// A first layout: every current item stays in the menu bar, in its current order, and one
    /// empty group waits for items to be dragged into it.
    public static func initial(items: [ItemID]) -> MenuLayout {
        let group = ItemGroup(name: "Hidden", symbol: "chevron.down.circle")
        return MenuLayout(bar: items.map(BarSlot.item) + [.group(group.id)], groups: [group])
    }

    // MARK: Lookups

    public func group(_ id: UUID) -> ItemGroup? { groups.first { $0.id == id } }

    public func groupIndex(_ id: UUID) -> Int? { groups.firstIndex { $0.id == id } }

    /// The group an item is nested in, or nil when it sits in the menu bar (or nowhere).
    public func groupContaining(_ item: ItemID) -> UUID? {
        groups.first { $0.slots.contains(.item(item)) }?.id
    }

    public func contains(_ item: ItemID) -> Bool {
        bar.contains(.item(item)) || groupContaining(item) != nil
    }

    /// Items that stay visible in the menu bar, left to right.
    public var barItems: [ItemID] {
        bar.compactMap { if case let .item(id) = $0 { return id } else { return nil } }
    }

    /// Items nested in groups, in group order then slot order.
    public var nestedItems: [ItemID] { groups.flatMap(\.items) }

    public var allItems: [ItemID] { barItems + nestedItems }

    // MARK: Editing

    /// Take an item out of wherever it is.
    public mutating func remove(_ item: ItemID) {
        bar.removeAll { $0 == .item(item) }
        for i in groups.indices { groups[i].slots.removeAll { $0 == .item(item) } }
    }

    /// Put an item in the menu bar at `index` (clamped), taking it out of wherever it was.
    public mutating func place(_ item: ItemID, inBarAt index: Int) {
        var index = index
        if let old = bar.firstIndex(of: .item(item)), old < index { index -= 1 }
        remove(item)
        bar.insert(.item(item), at: min(max(0, index), bar.count))
    }

    /// Nest an item in a group at `index` (clamped), taking it out of wherever it was.
    public mutating func place(_ item: ItemID, inGroup group: UUID, at index: Int) {
        guard let g = groupIndex(group) else { return }
        var index = index
        if let old = groups[g].slots.firstIndex(of: .item(item)), old < index { index -= 1 }
        remove(item)
        groups[g].slots.insert(.item(item), at: min(max(0, index), groups[g].slots.count))
    }

    /// macOS hides a whole app or nothing, so an app's items stay together: move the app's other
    /// items right after `item`, in the menu bar or the group it is in.
    public mutating func keepAppTogether(_ item: ItemID) {
        let siblings = allItems.filter { $0.bundleID == item.bundleID && $0 != item }
        for sibling in siblings.reversed() {
            if let g = groupContaining(item), let i = group(g)?.slots.firstIndex(of: .item(item)) {
                if groupContaining(sibling) != g { place(sibling, inGroup: g, at: i + 1) }
            } else if let i = bar.firstIndex(of: .item(item)), !bar.contains(.item(sibling)) {
                place(sibling, inBarAt: i + 1)
            }
        }
    }

    /// Move any slot of the menu bar (an item, a group icon or a separator) to `index`.
    public mutating func moveBarSlot(_ slot: BarSlot, to index: Int) {
        guard let old = bar.firstIndex(of: slot) else { return }
        bar.remove(at: old)
        let index = old < index ? index - 1 : index
        bar.insert(slot, at: min(max(0, index), bar.count))
    }

    /// Move a separator within a group's bar.
    public mutating func moveGroupSlot(_ slot: GroupSlot, inGroup group: UUID, to index: Int) {
        guard let g = groupIndex(group), let old = groups[g].slots.firstIndex(of: slot) else { return }
        groups[g].slots.remove(at: old)
        let index = old < index ? index - 1 : index
        groups[g].slots.insert(slot, at: min(max(0, index), groups[g].slots.count))
    }

    /// Add a group, with its icon at `index` in the menu bar (the end when nil).
    @discardableResult
    public mutating func addGroup(name: String, symbol: String = "folder", at index: Int? = nil) -> UUID {
        let group = ItemGroup(name: name, symbol: symbol)
        groups.append(group)
        bar.insert(.group(group.id), at: min(max(0, index ?? bar.count), bar.count))
        return group.id
    }

    /// Remove a group. Its items go back to the menu bar where the group's icon was, in order.
    public mutating func removeGroup(_ id: UUID) {
        guard let g = groupIndex(id) else { return }
        let items = groups[g].items
        let at = bar.firstIndex(of: .group(id)) ?? bar.count
        bar.removeAll { $0 == .group(id) }
        bar.insert(contentsOf: items.map(BarSlot.item), at: min(at, bar.count))
        groups.remove(at: g)
        if newItemsGroup == id { newItemsGroup = nil }
    }

    public mutating func updateGroup(_ id: UUID, name: String? = nil, symbol: String? = nil) {
        guard let g = groupIndex(id) else { return }
        if let name { groups[g].name = name }
        if let symbol { groups[g].symbol = symbol }
    }

    /// Add a separator line to the menu bar at `index`.
    @discardableResult
    public mutating func addBarSeparator(at index: Int) -> UUID {
        let id = UUID()
        bar.insert(.separator(id), at: min(max(0, index), bar.count))
        return id
    }

    /// Add a separator line inside a group's bar at `index`.
    @discardableResult
    public mutating func addGroupSeparator(inGroup group: UUID, at index: Int) -> UUID? {
        guard let g = groupIndex(group) else { return nil }
        let id = UUID()
        groups[g].slots.insert(.separator(id), at: min(max(0, index), groups[g].slots.count))
        return id
    }

    /// Start a new row in a group's bar at `index`.
    @discardableResult
    public mutating func addGroupRowBreak(inGroup group: UUID, at index: Int) -> UUID? {
        guard let g = groupIndex(group) else { return nil }
        let id = UUID()
        groups[g].slots.insert(.rowBreak(id), at: min(max(0, index), groups[g].slots.count))
        return id
    }

    /// Remove a separator or a row break.
    public mutating func removeSeparator(_ id: UUID) {
        bar.removeAll { $0 == .separator(id) }
        for i in groups.indices { groups[i].slots.removeAll { $0 == .separator(id) || $0 == .rowBreak(id) } }
    }

    // MARK: Keeping it consistent

    /// Add items the layout doesn't know yet. Because macOS hides per app, a new item whose app
    /// already has an item in the layout joins its sibling (in the menu bar or that group). Items
    /// from new apps go into `newItemsGroup`, else into the menu bar right before the first group
    /// icon (where an app's new item would appear on its own). Returns the items added.
    @discardableResult
    public mutating func adopt(_ present: [ItemID]) -> [ItemID] {
        var added: [ItemID] = []
        var brandNew: [ItemID] = []
        var seen = Set(allItems)
        for id in present {
            guard seen.insert(id).inserted else { continue }
            added.append(id)
            if let g = groups.firstIndex(where: { $0.slots.contains { $0.item?.bundleID == id.bundleID } }),
               let last = groups[g].slots.lastIndex(where: { $0.item?.bundleID == id.bundleID }) {
                groups[g].slots.insert(.item(id), at: last + 1)
            } else if let last = bar.lastIndex(where: {
                if case let .item(existing) = $0 { existing.bundleID == id.bundleID } else { false }
            }) {
                bar.insert(.item(id), at: last + 1)
            } else {
                brandNew.append(id)
            }
        }
        guard !brandNew.isEmpty else { return added }
        if let gid = newItemsGroup, let g = groupIndex(gid) {
            groups[g].slots.append(contentsOf: brandNew.map(GroupSlot.item))
        } else {
            let at = bar.firstIndex { if case .group = $0 { return true } else { return false } } ?? bar.count
            bar.insert(contentsOf: brandNew.map(BarSlot.item), at: at)
        }
        return added
    }

    /// Fix anything inconsistent: an item in two places, a group icon without a group or a group
    /// without an icon, duplicate divider IDs, separators or row breaks side by side (a row break
    /// wins over a separator next to it), or an app's items split across the menu bar and groups.
    /// (One at the end of a group is kept while editing; the group's bar leaves it out.)
    public mutating func normalize() {
        var seen = Set<ItemID>()
        var seenDividers = Set<UUID>()
        bar = bar.filter { slot in
            switch slot {
            case let .item(id): return seen.insert(id).inserted
            case let .separator(id): return seenDividers.insert(id).inserted
            case .group: return true
            }
        }
        for g in groups.indices {
            groups[g].slots = groups[g].slots.filter { slot in
                switch slot {
                case let .item(id): return seen.insert(id).inserted
                case let .separator(id), let .rowBreak(id): return seenDividers.insert(id).inserted
                }
            }
        }
        // macOS hides per app, so any app with a nested item is hidden whole: reunite any split
        // siblings into the first group holding that app so none are stranded in the menu bar.
        var nestedBundleIDs = Set<String>()
        for g in groups.indices {
            let groupItems = groups[g].items
            for item in groupItems where nestedBundleIDs.insert(item.bundleID).inserted {
                keepAppTogether(item)
            }
        }
        for g in groups.indices {
            groups[g].slots = Self.collapsedDividers(groups[g].slots)
        }
        let ids = Set(groups.map(\.id))
        var iconed = Set<UUID>()
        bar = bar.filter { slot in
            if case let .group(id) = slot { return ids.contains(id) && iconed.insert(id).inserted }
            return true
        }
        for group in groups where !iconed.contains(group.id) { bar.append(.group(group.id)) }
        bar = Self.collapsedSeparators(bar) { if case .separator = $0 { true } else { false } }
        if let n = newItemsGroup, !ids.contains(n) { newItemsGroup = nil }
    }

    /// No two separators side by side.
    public static func collapsedSeparators<T>(_ slots: [T], isSeparator: (T) -> Bool) -> [T] {
        var out: [T] = []
        for slot in slots {
            if isSeparator(slot), let last = out.last, isSeparator(last) { continue }
            out.append(slot)
        }
        return out
    }

    /// No two dividers side by side in a group: a row break takes the place of a separator next
    /// to it.
    static func collapsedDividers(_ slots: [GroupSlot]) -> [GroupSlot] {
        var out: [GroupSlot] = []
        for slot in slots {
            if slot.isDivider, let last = out.last, last.isDivider {
                if case .rowBreak = slot, case .separator = last { out[out.count - 1] = slot }
                continue
            }
            out.append(slot)
        }
        return out
    }

    /// No two separators side by side, and none at either end.
    public static func trimmedSeparators<T>(_ slots: [T], isSeparator: (T) -> Bool) -> [T] {
        var out = collapsedSeparators(slots, isSeparator: isSeparator)
        while let first = out.first, isSeparator(first) { out.removeFirst() }
        while let last = out.last, isSeparator(last) { out.removeLast() }
        return out
    }

    // MARK: Storage

    public static let defaultsKey = "layout"

    public static func load(from defaults: UserDefaults = .standard) -> MenuLayout? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        guard var layout = try? JSONDecoder().decode(MenuLayout.self, from: data) else { return nil }
        layout.normalize()
        return layout
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
