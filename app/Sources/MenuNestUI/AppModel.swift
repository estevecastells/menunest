import AppKit
import MenuNestKit
import Observation
import ServiceManagement
import SwiftUI

public struct Permissions: Equatable {
    public var accessibility: Bool
    public var screenRecording: Bool

    static var current: Permissions {
        Permissions(accessibility: AX.isTrusted, screenRecording: Capture.isAllowed)
    }
}

@MainActor
@Observable
public final class AppModel {
    public private(set) var layout: MenuLayout
    /// Other apps' items in the menu bar right now.
    public private(set) var items: [ItemID: MenuBarItem] = [:]
    /// The items' pictures, captured while they were on the screen.
    public private(set) var images: [ItemID: NSImage] = [:]
    public private(set) var permissions = Permissions.current
    public private(set) var arranging = false
    public private(set) var arrangeStatus: String?
    private(set) var openAtLogin = false
    /// Every item shows in the menu bar, until "Show All Items" is turned off again.
    private(set) var showingAll = false
    /// False on macOS versions without MenuBarAgent: there MenuNest can't hide anything.
    let canHide = MenuBarHider.isAvailable

    public let updates = Updates()
    var canArrange: Bool { permissions.accessibility }

    @ObservationIgnored private let scanner = Scanner()
    @ObservationIgnored private lazy var arranger = Arranger(scanner: scanner)
    @ObservationIgnored private var found: [FoundItem] = []
    @ObservationIgnored private var controls: ControlItems?
    @ObservationIgnored private let bar = BarPanel()
    @ObservationIgnored private var editor: NSWindow?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored private let hider = MenuBarHider()
    /// The app shown for a moment while one of its items is opened from a group's bar.
    @ObservationIgnored private var opening: (bundleID: String, token: UUID)?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// False until the first scan, on a first launch: the layout starts from what's in the menu bar.
    @ObservationIgnored private var hasLayout: Bool
    private var revealing: Bool { revealTask != nil }

    private static let loginItemConfiguredKey = "loginItemConfigured"

    public init() {
        let saved = MenuLayout.load()
        hasLayout = saved != nil
        layout = saved ?? MenuLayout()
        Capture.removeOldPictures()
        images = Capture.load(layout.allItems)

        let controls = ControlItems(layout: layout)
        controls.onGroupClick = { [weak self] id, button in self?.groupClicked(id, button: button) }
        controls.menuProvider = { [weak self] in self?.makeMenu() ?? NSMenu() }
        self.controls = controls
        bar.onClick = { [weak self] id in self?.open(id) }

        configureLoginItemOnFirstLaunch()
        applyHiding()
        watchApps()
        watchPermissions()
        updates.isBusy = { [weak self] in (self?.arranging ?? false) || (self?.revealing ?? false) }
        updates.start()

        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            self?.refresh()
            if saved == nil { self?.openEditor() }
        }
    }

    /// A static model for README screenshots: no status items, no scanning.
    public init(preview layout: MenuLayout, items: [MenuBarItem], images: [ItemID: NSImage]) {
        self.layout = layout
        self.items = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        self.images = images
        permissions = Permissions(accessibility: true, screenRecording: true)
        hasLayout = true
    }

    // MARK: Scanning

    /// Look for the items in the menu bar again. Cheap enough to run after every app launch.
    public func refresh() {
        guard permissions.accessibility else { return }
        refreshTask?.cancel()
        let scanner = self.scanner
        refreshTask = Task { [weak self] in
            let found = await Task.detached { scanner.scan() }.value
            guard !Task.isCancelled else { return }
            await self?.received(found)
            self?.refreshTask = nil
        }
    }

    private func received(_ found: [FoundItem]) async {
        self.found = found
        let others = found.filter { $0.ownIdentifier == nil }
        items = Dictionary(others.map { ($0.item.id, $0.item) }, uniquingKeysWith: { a, _ in a })
        if !hasLayout {
            hasLayout = true
            let movable = others.filter(\.item.isMovable)
            var initial = MenuLayout.initial(items: movable.filter { !$0.inOverflow }.map(\.item.id))
            if let group = initial.groups.first?.id {
                // What macOS already hid behind its » button starts in the group, and apps
                // installed later go straight into it, out of the crowded menu bar.
                for f in movable where f.inOverflow {
                    initial.place(f.item.id, inGroup: group, at: .max)
                    initial.keepAppTogether(f.item.id)
                }
                initial.newItemsGroup = group
            }
            initial.normalize()
            layout = initial
            layout.save()
            controls?.sync(with: layout)
        } else {
            var updated = layout
            let new = updated.adopt(others.filter(\.item.isMovable).map(\.item.id))
            if !new.isEmpty {
                log("new items: \(new.map(\.description).joined(separator: ", "))")
                layout = updated
                layout.save()
            }
        }
        // Pictures first: an item that is about to be hidden is still on the screen.
        await capturePictures(of: others)
        applyHiding()
    }

    // MARK: Hiding

    /// The apps whose items are nested in a group. macOS hides per app, so an app with any item
    /// in a group is hidden whole (the editor keeps an app's items together).
    var hiddenApps: Set<String> {
        Set(layout.nestedItems.map(\.bundleID))
    }

    /// Hide the nested apps, except while everything is shown or one is being opened.
    private func applyHiding() {
        guard !showingAll else {
            hider.release()
            return
        }
        var apps = hiddenApps
        if let opening { apps.remove(opening.bundleID) }
        hider.hide(apps)
    }

    /// Keep pictures of the items that are on the screen now.
    private func capturePictures(of found: [FoundItem]) async {
        guard permissions.screenRecording else { return }
        let visible = Dictionary(found.filter { $0.isDrawn && !$0.inOverflow && Arranger.reachable($0.item.frame) }.map { ($0.item.id, $0.item.frame) },
                                 uniquingKeysWith: { a, _ in a })
        var pictures = await Capture.pictures(of: visible)
        // An app MenuNest hides or shows meanwhile moves or goes: keep only the pictures of items
        // still drawn where they were.
        let after = await Task.detached { MenuBarAgent.drawn() }.value
        if !after.isEmpty {
            let pids = Dictionary(found.map { ($0.item.id, $0.item.pid) }, uniquingKeysWith: { a, _ in a })
            pictures = pictures.filter { id, _ in
                guard let frame = visible[id], let pid = pids[id] else { return false }
                return after.contains { $0.pid == pid && abs($0.frame.minX - frame.minX) < 1 && abs($0.frame.width - frame.width) < 1 }
            }
        }
        guard !pictures.isEmpty else { return }
        images.merge(pictures) { _, new in new }
        Capture.save(pictures)
    }

    func displayName(for id: ItemID) -> String {
        if let item = items[id] { return item.displayName }
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id.bundleID)
            .flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleName") as? String } ?? id.bundleID
        return id.name.isEmpty || id.name.hasPrefix("#") || id.name.contains(".") ? app : "\(app): \(id.name)"
    }

    func appIcon(for id: ItemID) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id.bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private func watchApps() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scanner.resetMisses()
                    // A launched app is let into the menu bar (or kept out) before it adds its item.
                    self.applyHiding()
                    // Give a launched app a moment to put its item in the menu bar.
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        if !self.arranging && !self.revealing { self.refresh() }
                    }
                }
            })
        }
    }

    // MARK: Permissions

    private func watchPermissions() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Permissions.current
                if now != self.permissions {
                    let gainedAX = now.accessibility && !self.permissions.accessibility
                    self.permissions = now
                    if gainedAX { self.refresh() }
                }
            }
        }
    }

    func requestAccessibility() {
        AX.requestTrust()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func requestScreenRecording() {
        Capture.requestAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    // MARK: Editing the layout

    func edit(_ change: (inout MenuLayout) -> Void) {
        var updated = layout
        change(&updated)
        updated.normalize()
        guard updated != layout else { return }
        let newlyHidden = Set(updated.nestedItems).subtracting(layout.nestedItems)
        layout = updated
        layout.save()
        controls?.sync(with: layout)
        if let open = bar.openGroup, layout.group(open) == nil { bar.close(notify: false) }
        arrangeStatus = nil
        let visible = found.filter { newlyHidden.contains($0.item.id) }
        Task { [weak self] in
            await self?.capturePictures(of: visible)
            self?.applyHiding()
        }
    }

    func drop(_ payloads: [String], on strip: Strip, at index: Int) -> Bool {
        guard let payload = payloads.first.flatMap(DragPayload.init(string:)) else { return false }
        if case .group = strip, case .group = payload { return false }
        // Rows belong to a group's bar; the menu bar has one.
        if case .bar = strip, payload.isRowBreak { return false }
        edit { l in
            switch (strip, payload) {
            case let (.bar, .item(id)):
                l.place(id, inBarAt: index)
            case let (.bar, .group(g)):
                l.moveBarSlot(.group(g), to: index)
            case let (.bar, .separator(s)):
                if l.bar.contains(.separator(s)) {
                    l.moveBarSlot(.separator(s), to: index)
                } else {
                    l.removeSeparator(s)
                    l.addBarSeparator(at: index)
                }
            case (.bar, .newSeparator):
                l.addBarSeparator(at: index)
            case let (.group(g), .item(id)):
                l.place(id, inGroup: g, at: index)
            case let (.group(g), .separator(s)):
                if l.group(g)?.slots.contains(.separator(s)) == true {
                    l.moveGroupSlot(.separator(s), inGroup: g, to: index)
                } else {
                    l.removeSeparator(s)
                    l.addGroupSeparator(inGroup: g, at: index)
                }
            case let (.group(g), .newSeparator):
                l.addGroupSeparator(inGroup: g, at: index)
            case let (.group(g), .rowBreak(r)):
                if l.group(g)?.slots.contains(.rowBreak(r)) == true {
                    l.moveGroupSlot(.rowBreak(r), inGroup: g, to: index)
                } else {
                    l.removeSeparator(r)
                    l.addGroupRowBreak(inGroup: g, at: index)
                }
            case let (.group(g), .newRowBreak):
                l.addGroupRowBreak(inGroup: g, at: index)
            case (.bar, .rowBreak), (.bar, .newRowBreak):
                break
            case (.group, .group):
                break
            }
            if case let .item(id) = payload { l.keepAppTogether(id) }
        }
        return true
    }

    // MARK: Arranging the real menu bar

    /// Move the real items until the menu bar matches the layout.
    func applyLayout() {
        guard !arranging, permissions.accessibility else { return }
        bar.close(notify: false)
        revealTask?.cancel()
        arranging = true
        arrangeStatus = "Moving items…"
        let arranger = self.arranger
        let wanted = layout.physicalOrder
        Task { [weak self] in
            let report = await Task.detached {
                await arranger.arrange(to: wanted) { message in
                    Task { @MainActor in self?.arrangeStatus = message }
                }
            }.value
            guard let self else { return }
            self.arranging = false
            self.arrangeStatus = Self.summary(report)
            self.refresh()
        }
    }

    private static func summary(_ report: Arranger.Report) -> String {
        var parts: [String] = []
        parts.append(report.moved == 0 ? "The menu bar already matches." : "Moved \(report.moved) \(report.moved == 1 ? "item" : "items").")
        if !report.failed.isEmpty { parts.append("Couldn't move \(report.failed.joined(separator: ", ")).") }
        if !report.unreachable.isEmpty {
            parts.append("Out of reach (off the screen or under the notch): \(report.unreachable.joined(separator: ", ")).")
        }
        return parts.joined(separator: " ")
    }

    func toggleShowAll() {
        showingAll.toggle()
        applyHiding()
        if showingAll {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                self?.refresh()
            }
        }
    }

    // MARK: A group's bar

    private func groupClicked(_ id: UUID, button: NSStatusBarButton) {
        if bar.openGroup == id {
            bar.close()
            return
        }
        guard let group = layout.group(id) else { return }
        let rows: [[BarCell]] = group.rows.map { row in
            row.compactMap { slot in
                switch slot {
                case let .item(item):
                    BarCell(id: "\(item.bundleID)|\(item.name)",
                            kind: .item(item, image: images[item] ?? appIcon(for: item).map(Self.small), name: displayName(for: item)))
                case let .separator(s):
                    BarCell(id: s.uuidString, kind: .separator)
                case .rowBreak:
                    nil
                }
            }
        }
        // The icon's window isn't a real one since macOS 26: anchor under the icon when it's on
        // the clicked display, otherwise at the pointer.
        let ownFrame = found.first { $0.ownIdentifier == OwnName.group(id) }?.currentFrame()
        bar.show(group: group, rows: rows, anchorFrame: ownFrame, under: button)
    }

    private static func small(_ icon: NSImage) -> NSImage {
        let copy = icon.copy() as? NSImage ?? icon
        copy.size = NSSize(width: 18, height: 18)
        return copy
    }

    /// Open a hidden item: let its app back into the menu bar, wait until MenuBarAgent draws the
    /// item, press it, and hide the app again once its menu or window has closed. Only that one
    /// app shows meanwhile, in its usual place, so its menu opens under it.
    func open(_ id: ItemID) {
        guard permissions.accessibility, !arranging else { return }
        revealTask?.cancel()
        let token = UUID()
        opening = (id.bundleID, token)
        applyHiding()
        let scanner = self.scanner
        revealTask = Task { [weak self] in
            await self?.reveal(id, scanner: scanner)
            guard let self, self.opening?.token == token else { return }
            self.opening = nil
            self.revealTask = nil
            self.applyHiding()
        }
    }

    private func reveal(_ id: ItemID, scanner: MenuNestKit.Scanner) async {
        // MenuBarAgent takes a moment to draw an item it lets back in; wait until it stops moving.
        var target: FoundItem?
        var last: CGRect?
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            let items = await Task.detached { scanner.items(ofApp: id.bundleID) }.value
            guard let match = items.first(where: { $0.item.id == id }) ?? items.first, match.isDrawn,
                  let frame = match.currentFrame(), Arranger.reachable(frame) else { continue }
            if frame == last {
                target = match
                break
            }
            last = frame
        }
        guard let target else {
            log("open: \(id) didn't come back where it can be clicked")
            return
        }
        // MenuBarAgent reports the final place before it has finished showing the item: a click
        // before then is lost, and a picture shows the icons sliding past.
        try? await Task.sleep(for: .milliseconds(700))
        await capturePictures(of: [target])
        let frame = target.currentFrame() ?? target.item.frame
        let before = PopupWatch.windows(of: target.item.pid)
        // A real click, as the user would make. Pressing the item through Accessibility opens
        // nothing for many apps that were just let back in (SwiftUI panels, some menus).
        log("open: \(id) at \(frame)")
        await Mouse.click(at: CGPoint(x: frame.midX, y: frame.midY))
        await PopupWatch.waitUntilClosed(pid: target.item.pid, before: before)
    }

    /// `--apply`: apply the saved layout to the menu bar a few seconds after launch. For development.
    public func applyAfterLaunch() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            self?.applyLayout()
        }
    }

    /// `--self-test <bundle id>`: open the app's group bar, then the app's item from it, close
    /// its menu with Escape, and log what MenuBarAgent draws at each step. For development.
    public func selfTest(_ bundleID: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, let id = self.layout.nestedItems.first(where: { $0.bundleID == bundleID }),
                  let group = self.layout.groupContaining(id), let button = self.controls?.button(forGroup: group) else {
                log("self-test: \(bundleID) isn't in a group")
                return
            }
            func drawn() async -> String {
                await Task.detached {
                    MenuBarAgent.drawn().compactMap { d in
                        NSRunningApplication(processIdentifier: d.pid)?.bundleIdentifier.flatMap { $0.hasPrefix("com.apple.") ? nil : "\($0)@\(Int(d.frame.minX))" }
                    }.joined(separator: " ")
                }.value
            }
            log("self-test: drawn: \(await drawn())")
            self.groupClicked(group, button: button)
            try? await Task.sleep(for: .seconds(1))
            await Diagnose.shot("selftest-bar")
            self.bar.close(notify: false)
            self.open(id)
            try? await Task.sleep(for: .seconds(2))
            log("self-test: while open: \(await drawn())")
            await Diagnose.shot("selftest-open")
            for down in [true, false] {
                CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .seconds(2))
            log("self-test: after Escape: \(await drawn())")
        }
    }

    // MARK: Windows and menus

    public func openEditor() {
        if editor == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "MenuNest Layout"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: LayoutEditor(model: self))
            window.center()
            window.setFrameAutosaveName("MenuNestLayout")
            editor = window
        }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        editor?.makeKeyAndOrderFront(nil)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(MenuAction("Edit Layout…", key: ",") { [weak self] in self?.openEditor() })
        let showAll = MenuAction("Show All Items in the Menu Bar") { [weak self] in self?.toggleShowAll() }
        showAll.state = showingAll ? .on : .off
        menu.addItem(showAll)
        menu.addItem(.separator())
        let login = MenuAction("Open at Login") { [weak self] in self?.setOpenAtLogin(!(self?.openAtLogin ?? true)) }
        login.state = openAtLogin ? .on : .off
        menu.addItem(login)
        let auto = MenuAction("Install Updates Automatically") { [weak self] in
            guard let self else { return }
            self.updates.autoInstall.toggle()
        }
        auto.state = updates.autoInstall ? .on : .off
        menu.addItem(auto)
        menu.addItem(MenuAction(updateMenuTitle) { [weak self] in
            guard let self else { return }
            if case .available = self.updates.state {
                Task { await self.updates.install() }
            } else {
                Task { await self.updates.check(userInitiated: true) }
            }
        })
        menu.addItem(.separator())
        menu.addItem(MenuAction("Log") { NSWorkspace.shared.open(Log.url) })
        menu.addItem(MenuAction("MenuNest on GitHub") {
            NSWorkspace.shared.open(URL(string: "https://github.com/\(UpdateConfig.repo)")!)
        })
        menu.addItem(.separator())
        menu.addItem(MenuAction("Quit MenuNest", key: "q") { NSApp.terminate(nil) })
        return menu
    }

    private var updateMenuTitle: String {
        switch updates.state {
        case let .available(version, _): "Update to \(version)"
        case .checking: "Checking for Updates…"
        case .upToDate: "MenuNest \(Updates.currentVersion) Is Up to Date"
        case let .installing(step): step
        case .failed: "Check for Updates (last check failed)"
        case .idle: "Check for Updates"
        }
    }

    /// Before quitting, show every item, so nothing stays hidden without MenuNest. (The hiding
    /// ends with MenuNest's process anyway, even after a crash.)
    public func prepareToQuit() {
        bar.close(notify: false)
        hider.release()
    }

    // MARK: Open at login

    private func configureLoginItemOnFirstLaunch() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: Self.loginItemConfiguredKey) {
            defaults.set(true, forKey: Self.loginItemConfiguredKey)
            setOpenAtLogin(true)
        }
        refreshLoginItem()
    }

    func refreshLoginItem() {
        let state = SMAppService.mainApp.status
        openAtLogin = state == .enabled || state == .requiresApproval
    }

    func setOpenAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log("login item: \(error.localizedDescription)")
        }
        refreshLoginItem()
    }
}

/// An NSMenuItem that runs a closure.
final class MenuAction: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}

func log(_ message: String) {
    Log.write(message)
}
