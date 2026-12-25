import AppKit
import MenuNestKit
import SwiftUI

/// The layout window: the menu bar and every group as rows of icons. Drag icons between rows to
/// nest or un-nest them, drag within a row to reorder, and drop separators between them. Nothing
/// moves in the real menu bar until Apply.
public struct LayoutEditor: View {
    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PermissionsBanner(model: model)
                    StripSection(model: model, strip: .bar)
                    ForEach(model.layout.groups) { group in
                        StripSection(model: model, strip: .group(group.id))
                    }
                    Button {
                        model.edit { $0.addGroup(name: "Group \($0.groups.count + 1)", symbol: GroupSymbols.all[$0.groups.count % GroupSymbols.all.count]) }
                    } label: {
                        Label("New group", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(18)
            }
            Divider()
            Footer(model: model)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

// MARK: - Rows

/// A row of the editor: the menu bar, or one group's drop-down bar.
enum Strip: Hashable {
    case bar
    case group(UUID)
}

/// What is being dragged, as a string (SwiftUI drags strings without declaring a file type).
enum DragPayload: Codable, Hashable {
    case item(ItemID)
    case group(UUID)
    case separator(UUID)
    case newSeparator
    case rowBreak(UUID)
    case newRowBreak

    var isRowBreak: Bool {
        switch self {
        case .rowBreak, .newRowBreak: true
        default: false
        }
    }

    var string: String { String(decoding: (try? JSONEncoder().encode(self)) ?? Data(), as: UTF8.self) }

    init?(string: String) {
        guard let value = try? JSONDecoder().decode(DragPayload.self, from: Data(string.utf8)) else { return nil }
        self = value
    }
}

@MainActor
private struct StripSection: View {
    let model: AppModel
    let strip: Strip

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            StripRow(model: model, strip: strip)
        }
    }

    @ViewBuilder private var header: some View {
        switch strip {
        case .bar:
            VStack(alignment: .leading, spacing: 2) {
                Text("Menu bar").font(.headline)
                Text("Left to right, as in the menu bar. Drag an icon into a group below to nest it there.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case let .group(id):
            if let group = model.layout.group(id) {
                GroupHeader(model: model, group: group)
            }
        }
    }
}

@MainActor
private struct GroupHeader: View {
    let model: AppModel
    let group: ItemGroup
    @State private var name = ""

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(GroupSymbols.all, id: \.self) { symbol in
                    Button { model.edit { $0.updateGroup(group.id, symbol: symbol) } } label: {
                        Label(symbol, systemImage: symbol)
                    }
                }
            } label: {
                Image(systemName: group.symbol)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("The group's icon in the menu bar")

            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .font(.headline)
                .frame(maxWidth: 220)
                .onSubmit { model.edit { $0.updateGroup(group.id, name: name) } }
                .onAppear { name = group.name }
                .onChange(of: group.name) { _, new in name = new }

            Spacer()

            Toggle("New items go here", isOn: Binding(
                get: { model.layout.newItemsGroup == group.id },
                set: { on in model.edit { $0.newItemsGroup = on ? group.id : nil } }))
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("Items that appear in the menu bar for the first time are nested in this group")

            Button(role: .destructive) {
                model.edit { $0.removeGroup(group.id) }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete the group; its items go back to the menu bar")
        }
    }
}

@MainActor
private struct StripRow: View {
    let model: AppModel
    let strip: Strip
    @State private var endTargeted = false

    var body: some View {
        let chips = self.chips
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(chips.enumerated()), id: \.element.id) { index, chip in
                    ChipView(model: model, strip: strip, chip: chip, index: index)
                }
                // Drop here to put something at the end of the row.
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3]))
                    .foregroundStyle(endTargeted ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: chips.isEmpty ? 220 : 44, height: 44)
                    .overlay {
                        if chips.isEmpty {
                            Text(strip == .bar ? "Drop icons here" : "Drop icons here to nest them")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .dropDestination(for: String.self) { payloads, _ in
                        model.drop(payloads, on: strip, at: chips.count)
                    } isTargeted: { endTargeted = $0 }
            }
            .padding(6)
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var chips: [Chip] {
        switch strip {
        case .bar:
            return model.layout.bar.map { slot in
                switch slot {
                case let .item(id): .init(kind: .item(id))
                case let .group(id): .init(kind: .group(id))
                case let .separator(id): .init(kind: .separator(id))
                }
            }
        case let .group(gid):
            return (model.layout.group(gid)?.slots ?? []).map { slot in
                switch slot {
                case let .item(id): .init(kind: .item(id))
                case let .separator(id): .init(kind: .separator(id))
                case let .rowBreak(id): .init(kind: .rowBreak(id))
                }
            }
        }
    }
}

struct Chip: Identifiable, Hashable {
    enum Kind: Hashable {
        case item(ItemID)
        case group(UUID)
        case separator(UUID)
        case rowBreak(UUID)
    }

    var kind: Kind

    var id: String {
        switch kind {
        case let .item(i): "i:\(i.bundleID)|\(i.name)"
        case let .group(g): "g:\(g)"
        case let .separator(s): "s:\(s)"
        case let .rowBreak(r): "r:\(r)"
        }
    }

    var payload: DragPayload {
        switch kind {
        case let .item(i): .item(i)
        case let .group(g): .group(g)
        case let .separator(s): .separator(s)
        case let .rowBreak(r): .rowBreak(r)
        }
    }
}

@MainActor
private struct ChipView: View {
    let model: AppModel
    let strip: Strip
    let chip: Chip
    let index: Int
    @State private var targeted = false

    var body: some View {
        content
            .frame(height: 44)
            .overlay(alignment: .leading) {
                // Where a drop lands: before this chip.
                if targeted {
                    Capsule().fill(Color.accentColor).frame(width: 3).offset(x: -3.5)
                }
            }
            .draggable(chip.payload.string) { content.opacity(0.85) }
            .dropDestination(for: String.self) { payloads, _ in
                model.drop(payloads, on: strip, at: index)
            } isTargeted: { targeted = $0 }
            .contextMenu { menu }
    }

    @ViewBuilder private var content: some View {
        switch chip.kind {
        case let .item(id):
            let present = model.items[id]
            VStack(spacing: 3) {
                ItemPicture(image: model.images[id], fallback: present?.appIcon ?? model.appIcon(for: id))
                Text(model.displayName(for: id))
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .frame(maxWidth: 70)
                    .foregroundStyle(present == nil ? .tertiary : .secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
            .opacity(present == nil ? 0.55 : 1)
            .help(present == nil ? "\(model.displayName(for: id)) (not in the menu bar right now)" : model.displayName(for: id))
        case let .group(id):
            let group = model.layout.group(id)
            VStack(spacing: 3) {
                Image(systemName: group?.symbol ?? "folder")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 24, height: 22)
                    .foregroundStyle(.white)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.accentColor))
                Text(group?.name ?? "Group").font(.system(size: 9, weight: .medium)).lineLimit(1).frame(maxWidth: 70)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .help("The \(group?.name ?? "group") icon. Click it in the menu bar to open its items below.")
        case .separator:
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.secondary)
                .frame(width: 2, height: 30)
                .padding(.horizontal, 8)
                .frame(height: 44)
                .contentShape(Rectangle())
                .help("Separator. Right-click to remove it.")
        case .rowBreak:
            VStack(spacing: 3) {
                Image(systemName: "arrow.turn.down.left")
                    .font(.system(size: 13, weight: .medium))
                    .frame(height: 20)
                Text("New row").font(.system(size: 9))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .frame(height: 44)
            .contentShape(Rectangle())
            .help("Row break: what follows goes in a new row of the bar, below a line. Right-click to remove it.")
        }
    }

    @ViewBuilder private var menu: some View {
        switch chip.kind {
        case let .item(id):
            if strip != .bar {
                Button("Move to the Menu Bar") {
                    model.edit {
                        $0.place(id, inBarAt: $0.bar.count)
                        $0.keepAppTogether(id)
                    }
                }
            }
            ForEach(model.layout.groups.filter { strip != .group($0.id) }) { group in
                Button("Nest in \(group.name)") {
                    model.edit {
                        $0.place(id, inGroup: group.id, at: Int.max)
                        $0.keepAppTogether(id)
                    }
                }
            }
            if model.items[id] == nil {
                Divider()
                Button("Forget") { model.edit { $0.remove(id) } }
            }
        case let .group(id):
            Button("Delete Group") { model.edit { $0.removeGroup(id) } }
        case let .separator(id):
            Button("Remove Separator") { model.edit { $0.removeSeparator(id) } }
        case let .rowBreak(id):
            Button("Remove Row Break") { model.edit { $0.removeSeparator(id) } }
        }
    }
}

/// An item's picture as captured from the menu bar, else its app's icon.
private struct ItemPicture: View {
    let image: NSImage?
    let fallback: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).renderingMode(image.isTemplate ? .template : .original)
                    .interpolation(.high).resizable().scaledToFit().foregroundStyle(.primary)
            } else if let fallback {
                Image(nsImage: fallback).resizable().scaledToFit().padding(2)
            } else {
                Image(systemName: "questionmark.square.dashed").resizable().scaledToFit().padding(3)
            }
        }
        .frame(minWidth: 18, maxWidth: 66, minHeight: 20, maxHeight: 20)
        .padding(.horizontal, 2)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(image == nil ? 0 : 0.55)))
    }
}

// MARK: - Footer and permissions

@MainActor
private struct Footer: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Label("Separator", systemImage: "line.diagonal")
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().strokeBorder(.secondary.opacity(0.6)))
                .draggable(DragPayload.newSeparator.string) {
                    RoundedRectangle(cornerRadius: 1).fill(Color.secondary).frame(width: 2, height: 30)
                }
                .help("Drag into the menu bar row or a group to add a separator line")
            Label("Row Break", systemImage: "arrow.turn.down.left")
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().strokeBorder(.secondary.opacity(0.6)))
                .draggable(DragPayload.newRowBreak.string) {
                    Image(systemName: "arrow.turn.down.left").font(.system(size: 15, weight: .medium))
                }
                .help("Drag into a group to start a new row in its bar")
            Button("Reload Items") { model.refresh() }
                .help("Look again for the items in the menu bar")
            Spacer()
            status
            Button("Apply to Menu Bar") { model.applyLayout() }
                .keyboardShortcut(.defaultAction)
                .disabled(model.arranging || !model.canArrange)
                .help(model.canArrange ? "Move the items in the menu bar to match this layout" : "MenuNest needs Accessibility access first")
        }
    }

    @ViewBuilder private var status: some View {
        if !model.canHide {
            Label("This version of macOS can't hide menu bar items, so nested items stay in the menu bar too.",
                  systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        } else if model.arranging {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(model.arrangeStatus ?? "Arranging…").font(.caption).foregroundStyle(.secondary)
            }
        } else if let message = model.arrangeStatus {
            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

@MainActor
struct PermissionsBanner: View {
    let model: AppModel

    var body: some View {
        if !model.permissions.accessibility || !model.permissions.screenRecording {
            VStack(alignment: .leading, spacing: 8) {
                if !model.permissions.accessibility {
                    row("Accessibility", "to find the menu bar items, move them and open them from a group's bar.",
                        granted: false) { model.requestAccessibility() }
                }
                if !model.permissions.screenRecording {
                    row("Screen Recording", "to show the items' real icons in the groups' bars. Without it, MenuNest shows each app's icon.",
                        granted: false) { model.requestScreenRecording() }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
        }
    }

    private func row(_ name: String, _ why: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label {
                Text("**\(name)** \(why)").font(.callout).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Spacer()
            Button("Allow…", action: action).controlSize(.small)
        }
    }
}

enum GroupSymbols {
    static let all = [
        "chevron.down.circle", "folder", "tray.full", "square.grid.2x2", "ellipsis.circle", "star", "briefcase",
        "wrench.and.screwdriver", "bolt", "cloud", "lock", "bubble.left.and.bubble.right", "music.note",
        "gamecontroller", "hammer", "paintbrush", "leaf", "flame", "moon", "circle.grid.3x3",
    ]
}
