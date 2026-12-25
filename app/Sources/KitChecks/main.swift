// Checks for the layout and the move planning: `swift run KitChecks`. Exits non-zero on failure.
// Needs no permissions and touches no menu bar.

import CoreGraphics
import CryptoKit
import Foundation
import MenuNestKit

var failures = 0
var passed = 0

func check(_ condition: Bool, _ name: String, line: UInt = #line) {
    if condition {
        passed += 1
    } else {
        failures += 1
        print("FAIL \(name) (line \(line))")
    }
}

let dropbox = ItemID(bundleID: "com.getdropbox.dropbox")
let onePassword = ItemID(bundleID: "com.1password.1password")
let slack = ItemID(bundleID: "com.tinyspeck.slackmacgap")
let wifi = ItemID(bundleID: "com.apple.controlcenter", name: "WiFi")
let battery = ItemID(bundleID: "com.apple.controlcenter", name: "Battery")

// MARK: MenuLayout: first launch

do {
    let layout = MenuLayout.initial(items: [dropbox, onePassword])
    check(layout.barItems == [dropbox, onePassword], "initial: items stay in the menu bar, in order")
    check(layout.groups.count == 1 && layout.groups[0].slots.isEmpty, "initial: one empty group")
    check(layout.bar.last == .group(layout.groups[0].id), "initial: the group icon is last")
}

// MARK: MenuLayout: nesting, un-nesting, reordering

do {
    var layout = MenuLayout.initial(items: [dropbox, onePassword, slack])
    let g = layout.groups[0].id
    layout.place(dropbox, inGroup: g, at: 0)
    layout.place(slack, inGroup: g, at: 99)
    check(layout.barItems == [onePassword], "nest: only 1Password stays in the menu bar")
    check(layout.group(g)?.items == [dropbox, slack], "nest: the group holds Dropbox then Slack")
    check(layout.groupContaining(slack) == g, "nest: Slack is found in the group")

    layout.place(slack, inGroup: g, at: 0)
    check(layout.group(g)?.items == [slack, dropbox], "reorder in group: Slack first")
    layout.place(dropbox, inGroup: g, at: 2)
    check(layout.group(g)?.items == [slack, dropbox], "reorder in group: moving to the end after itself is a no-op")

    layout.place(dropbox, inBarAt: 0)
    check(layout.barItems == [dropbox, onePassword] && layout.group(g)?.items == [slack], "un-nest: Dropbox back first in the bar")
    check(layout.allItems.count == 3, "un-nest: nothing lost or duplicated")

    layout.place(dropbox, inBarAt: 2)
    check(layout.barItems == [onePassword, dropbox], "bar reorder: moving right accounts for the removed slot")
}

// MARK: MenuLayout: groups and separators

do {
    var layout = MenuLayout.initial(items: [dropbox, onePassword])
    let first = layout.groups[0].id
    let second = layout.addGroup(name: "Work", symbol: "briefcase", at: 0)
    check(layout.bar.first == .group(second), "add group: icon where asked")
    layout.place(dropbox, inGroup: second, at: 0)
    layout.place(onePassword, inGroup: second, at: 1)
    let sep = layout.addGroupSeparator(inGroup: second, at: 1)!
    check(layout.group(second)?.slots == [.item(dropbox), .separator(sep), .item(onePassword)], "group separator between items")

    let barSep = layout.addBarSeparator(at: 1)
    check(layout.bar == [.group(second), .separator(barSep), .group(first)], "bar separator between the two group icons")

    layout.removeGroup(second)
    check(layout.groups.map(\.id) == [first], "remove group: gone")
    check(layout.bar == [.item(dropbox), .item(onePassword), .separator(barSep), .group(first)],
          "remove group: its items return where its icon was")

    layout.moveBarSlot(.separator(barSep), to: 0)
    check(layout.bar.first == .separator(barSep), "move a separator to the front")
}

// MARK: MenuLayout: new items and repairs

do {
    var layout = MenuLayout.initial(items: [dropbox])
    let added = layout.adopt([dropbox, slack])
    check(added == [slack], "adopt: only the new item")
    check(layout.barItems == [dropbox, slack], "adopt: new items go before the first group icon")

    let g = layout.groups[0].id
    layout.newItemsGroup = g
    layout.adopt([wifi])
    check(layout.group(g)?.items == [wifi], "adopt: into the new-items group when set")

    // A damaged layout: an item twice, a missing group icon, separators side by side.
    let s1 = UUID(), s2 = UUID(), s3 = UUID()
    var broken = MenuLayout(bar: [.item(dropbox), .separator(s1), .separator(s2), .group(UUID())],
                        groups: [ItemGroup(name: "G", slots: [.separator(s3), .item(dropbox), .item(battery)])])
    broken.normalize()
    check(broken.allItems == [dropbox, battery], "normalize: the duplicate is dropped from the group")
    check(broken.bar.filter { if case .separator = $0 { true } else { false } }.count == 1, "normalize: adjacent separators collapse")
    check(broken.bar.contains(.group(broken.groups[0].id)), "normalize: a group without an icon gets one")
    check(broken.groups[0].slots == [.separator(s3), .item(battery)], "normalize: an edge separator stays while editing")
    check(MenuLayout.trimmedSeparators(broken.groups[0].slots) { if case .separator = $0 { true } else { false } } == [.item(battery)],
          "the group's bar leaves edge separators out")

    let data = try! JSONEncoder().encode(layout)
    let back = try! JSONDecoder().decode(MenuLayout.self, from: data)
    check(back == layout, "layout survives a save and load")
}

// MARK: MenuLayout: an app's items stay together

do {
    let slackHuddle = ItemID(bundleID: slack.bundleID, name: "huddle")
    var layout = MenuLayout.initial(items: [dropbox, slack, onePassword, slackHuddle])
    let g = layout.groups[0].id
    layout.place(slack, inGroup: g, at: 0)
    layout.keepAppTogether(slack)
    check(layout.group(g)?.items == [slack, slackHuddle], "together: nesting one item nests its app's other items after it")
    check(layout.barItems == [dropbox, onePassword], "together: the menu bar keeps the other apps")
    layout.place(slackHuddle, inBarAt: 1)
    layout.keepAppTogether(slackHuddle)
    check(layout.barItems == [dropbox, slackHuddle, slack, onePassword], "together: un-nesting brings the app's items back next to it")
    check(layout.group(g)?.items == [], "together: the group is left empty")
    layout.keepAppTogether(dropbox)
    check(layout.barItems == [dropbox, slackHuddle, slack, onePassword], "together: an app with one item changes nothing")

    // Adopting a new icon for an app already in the menu bar keeps it in the menu bar instead of
    // sending it to newItemsGroup (which would hide the whole app).
    layout.newItemsGroup = g
    let slackCall = ItemID(bundleID: slack.bundleID, name: "call")
    let adoptedBar = layout.adopt([slackCall, slackCall])
    check(adoptedBar == [slackCall], "adopt: duplicate entries in present are adopted once")
    check(layout.barItems == [dropbox, slackHuddle, slack, slackCall, onePassword],
          "adopt: new sibling of a visible app joins it in the menu bar, not newItemsGroup")
    check(layout.group(g)?.items == [], "adopt: newItemsGroup stays empty when sibling is in the bar")

    // Adopting a new icon for an app already nested in a group joins that group, not the bar or another group.
    let work = layout.addGroup(name: "Work", symbol: "briefcase")
    layout.place(slack, inGroup: work, at: 0)
    layout.keepAppTogether(slack)
    let slackScreen = ItemID(bundleID: slack.bundleID, name: "screen")
    let adoptedNested = layout.adopt([slackScreen])
    check(adoptedNested == [slackScreen], "adopt: returns newly adopted nested sibling")
    check(layout.group(work)?.items == [slack, slackHuddle, slackCall, slackScreen],
          "adopt: new sibling of a nested app joins its existing group")
    check(layout.group(g)?.items == [], "adopt: newItemsGroup does not steal a sibling from another group")

    // normalize() heals a layout where an app was split between the menu bar and a group, or across groups,
    // and drops non-adjacent duplicate divider IDs.
    let dupSep = UUID()
    let g1 = UUID(), g2 = UUID()
    var split = MenuLayout(
        bar: [.item(slack), .separator(dupSep), .item(dropbox), .separator(dupSep), .group(g1), .group(g2)],
        groups: [
            ItemGroup(id: g1, name: "G1", slots: [.item(slackHuddle)]),
            ItemGroup(id: g2, name: "G2", slots: [.item(slackCall)]),
        ]
    )
    split.normalize()
    check(split.barItems == [dropbox], "normalize: split app's bar item reunites with its nested siblings")
    check(split.group(g1)?.items == [slackHuddle, slack, slackCall],
          "normalize: all siblings of a split app reunite in the first group holding it")
    check(split.group(g2)?.items == [], "normalize: secondary group no longer holds a split sibling")
    check(split.bar.filter { $0 == .separator(dupSep) }.count == 1,
          "normalize: non-adjacent duplicate separator UUIDs are deduplicated")

    // normalize() leaves siblings already in the same group (and dividers between them) untouched.
    let innerSep = UUID()
    var sameGroup = MenuLayout(
        bar: [.group(g1)],
        groups: [ItemGroup(id: g1, name: "G1", slots: [.item(slack), .separator(innerSep), .item(slackHuddle)])]
    )
    sameGroup.normalize()
    check(sameGroup.group(g1)?.slots == [.item(slack), .separator(innerSep), .item(slackHuddle)],
          "normalize: preserves order and separator when an app's items are already in one group")
}

// MARK: Move planning

func planned(_ current: [String], _ wanted: [String]) -> (order: [String], moves: Int) {
    var order = current
    let moves = MovePlan.moves(from: current, to: wanted)
    for m in moves { MovePlan.apply(m, to: &order) }
    return (order, moves.count)
}

do {
    check(planned(["A", "B", "C"], ["A", "B", "C"]).moves == 0, "plan: nothing to do")
    let one = planned(["A", "B", "C", "D"], ["B", "C", "D", "A"])
    check(one.order == ["B", "C", "D", "A"] && one.moves == 1, "plan: one item to the far right is one move (\(one))")
    let front = planned(["A", "B", "C", "D"], ["D", "A", "B", "C"])
    check(front.order == ["D", "A", "B", "C"] && front.moves == 1, "plan: one item to the far left is one move")
    let reverse = planned(["A", "B", "C", "D"], ["D", "C", "B", "A"])
    check(reverse.order == ["D", "C", "B", "A"] && reverse.moves == 3, "plan: reversing four items takes three moves")
    // Unknown items (system ones, or items the layout doesn't mention) stay where they are.
    let mixed = planned(["X", "A", "Y", "B", "C"], ["C", "A", "B"])
    check(mixed.order.filter { $0 != "X" && $0 != "Y" } == ["C", "A", "B"] && mixed.moves == 1, "plan: unknown items are left alone")
    check(planned(["A", "B"], ["B", "Z", "A"]).order == ["B", "A"], "plan: missing wanted items are skipped")

    // Duplicate items in current must not trick LIS into skipping required moves.
    let dupCurrent = MovePlan.moves(from: ["A", "B", "A"], to: ["B", "A"])
    check(dupCurrent.count == 1, "plan: duplicate item in current still plans the needed move (\(dupCurrent))")
    // Duplicate items in wanted must not trap in Dictionary(uniqueKeysWithValues:).
    let dupWanted = MovePlan.moves(from: ["A", "B", "C"], to: ["C", "A", "C", "B"])
    var dupOrder = ["A", "B", "C"]
    for m in dupWanted { MovePlan.apply(m, to: &dupOrder) }
    check(dupOrder == ["C", "A", "B"], "plan: duplicate item in wanted is deduplicated without crashing (\(dupOrder))")

    // Many random shuffles: the plan always reaches the wanted order, never in more moves than items.
    var rng = SystemRandomNumberGenerator()
    var allGood = true
    for _ in 0..<500 {
        let n = Int.random(in: 0...12, using: &rng)
        let items = (0..<n).map { "i\($0)" }
        let current = items.shuffled(using: &rng)
        let wanted = items.shuffled(using: &rng)
        let result = planned(current, wanted)
        if result.order != wanted || result.moves > max(0, n - 1) { allGood = false; print("bad plan: \(current) → \(wanted)") }
    }
    check(allGood, "plan: 500 random shuffles all reach the wanted order")
}

// MARK: Layout: rows in a group's bar

do {
    let a = ItemID(bundleID: "a"), b = ItemID(bundleID: "b"), c = ItemID(bundleID: "c")
    let s1 = UUID(), r1 = UUID(), r2 = UUID()
    var group = ItemGroup(name: "G", slots: [.item(a), .separator(s1), .rowBreak(r1), .item(b), .rowBreak(r2), .item(c)])
    check(group.rows == [[.item(a)], [.item(b)], [.item(c)]], "rows: row breaks split the bar, a separator at a row's end goes")
    group.slots = [.rowBreak(r1), .item(a), .rowBreak(r2)]
    check(group.rows == [[.item(a)]], "rows: empty rows are left out")
    group.slots = [.item(a), .separator(s1), .item(b)]
    check(group.rows == [[.item(a), .separator(s1), .item(b)]], "rows: without row breaks the bar is one row")

    let g = UUID()
    var layout = MenuLayout(bar: [.group(g)], groups: [ItemGroup(id: g, name: "G", slots: [.item(a), .separator(s1), .rowBreak(r1), .item(b)])])
    layout.normalize()
    check(layout.groups[0].slots == [.item(a), .rowBreak(r1), .item(b)], "rows: a row break takes the place of a separator beside it")
    let added = layout.addGroupRowBreak(inGroup: g, at: 1)
    check(added != nil && layout.groups[0].slots.contains(.rowBreak(added!)), "rows: a row break can be added")
    layout.removeSeparator(added!)
    check(!layout.groups[0].slots.contains(.rowBreak(added!)), "rows: a row break can be removed")
    let decoded = (try? JSONEncoder().encode(layout)).flatMap { try? JSONDecoder().decode(MenuLayout.self, from: $0) }
    check(decoded == layout, "rows: a layout with row breaks is saved and loaded")
}

// MARK: Capture: one-colour pictures

do {
    func image(_ fill: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) -> CGImage {
        let w = 8, h = 8
        var pixels = [UInt8]()
        for y in 0..<h { for x in 0..<w { let p = fill(x, y); pixels += [p.0, p.1, p.2, p.3] } }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
    check(Capture.look(of: image { x, _ in x < 4 ? (0, 0, 0, 255) : (0, 0, 0, 0) }) == (true, true), "picture: a black glyph on clear is one colour")
    check(Capture.look(of: image { x, _ in x < 4 ? (128, 128, 128, 128) : (0, 0, 0, 0) }) == (true, true), "picture: a half-clear white glyph is one colour")
    check(Capture.look(of: image { x, _ in x < 4 ? (250, 200, 20, 255) : (0, 0, 0, 0) }) == (true, false), "picture: a yellow glyph keeps its colour")
    check(!Capture.look(of: image { _, _ in (0, 0, 0, 0) }).visible, "picture: an empty picture is dropped")

    let glyph = image { x, _ in x < 4 ? (0, 0, 0, 255) : (0, 0, 0, 0) }
    let moved = image { x, _ in (2..<6).contains(x) ? (0, 0, 0, 255) : (0, 0, 0, 0) }
    let tinted = image { x, y in x < 4 ? (0, 0, 0, 255) : (x == 7 && y == 7 ? (20, 20, 20, 20) : (0, 0, 0, 0)) }
    check(Capture.settled(glyph, glyph), "picture: two equal shots have settled")
    check(Capture.settled(glyph, tinted), "picture: a faint change still counts as settled")
    check(!Capture.settled(glyph, moved), "picture: an icon sliding past has not settled")
}

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
