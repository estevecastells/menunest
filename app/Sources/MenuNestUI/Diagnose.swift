import AppKit
import ApplicationServices
import MenuNestKit
import ScreenCaptureKit

/// `open MenuNest.app --args --diagnose [--hide <bundle id>]`: writes what this macOS draws in the
/// menu bar to the log (or hides one app and shows it again), then quits. Run it through `open` so the app's own
/// Accessibility permission applies (a shell would ask for the terminal's).
@MainActor
public enum Diagnose {
    public static func run() {
        Task { @MainActor in
            await steps()
            Log.write("diagnose: done")
            Log.flush()
            NSApp.terminate(nil)
        }
    }

    private static func dump(_ title: String) async {
        let found = await Task.detached { Scanner().scan() }.value
        Log.write("diagnose: --- \(title): \(found.count) items")
        for f in found {
            let r = f.item.frame
            Log.write(String(format: "diagnose:   x=%7.1f w=%5.1f y=%4.1f h=%4.1f  %@%@  reachable=%@", r.minX, r.width, r.minY, r.height,
                             f.item.id.description, f.ownIdentifier.map { " [own \($0)]" } ?? "", Arranger.reachable(r) ? "yes" : "no"))
        }
        for line in drawn() { Log.write("diagnose:   drawn \(line)") }
    }

    /// What MenuBarAgent says it draws: its windows' children, with the owning process.
    nonisolated static func drawn() -> [String] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else {
            return ["no MenuBarAgent"]
        }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return ["MenuBarAgent has no AX windows"] }
        var out: [String] = []
        for (w, window) in windows.prefix(1).enumerated() {
            var kids: AnyObject?
            AXUIElementCopyAttributeValue(window, kAXChildrenAttribute as CFString, &kids)
            for child in (kids as? [AXUIElement]) ?? [] {
                var pid: pid_t = 0
                AXUIElementGetPid(child, &pid)
                let ownerPID = firstForeignPID(child, agent: agent.processIdentifier) ?? pid
                let bundle = NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier ?? "pid \(ownerPID)"
                var role: AnyObject?, ident: AnyObject?, desc: AnyObject?
                AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role)
                AXUIElementCopyAttributeValue(child, kAXIdentifierAttribute as CFString, &ident)
                AXUIElementCopyAttributeValue(child, kAXDescriptionAttribute as CFString, &desc)
                let frame = axFrame(child) ?? .zero
                out.append(String(format: "w%d x=%7.1f y=%5.1f w=%5.1f h=%4.1f  %@ role=%@ id=%@ desc=%@", w, frame.minX, frame.minY, frame.width, frame.height, bundle,
                                  (role as? String) ?? "-", (ident as? String) ?? "-", (desc as? String) ?? "-"))
            }
        }
        return out
    }

    nonisolated private static func firstForeignPID(_ element: AXUIElement, agent: pid_t, depth: Int = 0) -> pid_t? {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        if pid != agent { return pid }
        guard depth < 3 else { return nil }
        var kids: AnyObject?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &kids)
        for k in (kids as? [AXUIElement]) ?? [] {
            if let p = firstForeignPID(k, agent: agent, depth: depth + 1) { return p }
        }
        return nil
    }

    nonisolated private static func axFrame(_ e: AXUIElement) -> CGRect? {
        var p: AnyObject?, s: AnyObject?
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &s) == .success else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        // swiftlint:disable force_cast
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        // swiftlint:enable force_cast
        return CGRect(origin: point, size: size)
    }

    /// The top 140 points of the main display, to ~/Library/Logs/menunest-<name>.png.
    /// Press an app's item as it is, hidden or not, and log what it opens and where:
    /// `--press <bundle id>`. Escape closes it afterwards.
    static func pressTest(_ bundleID: String) async {
        let items = await Task.detached { Scanner().items(ofApp: bundleID) }.value
        guard let target = items.first else {
            Log.write("diagnose: \(bundleID) has no items")
            return
        }
        Log.write("diagnose: \(bundleID) item at \(target.item.frame), drawn \(target.isDrawn)")
        let before = PopupWatch.windows(of: target.item.pid)
        let f = target.currentFrame() ?? target.item.frame
        await Mouse.click(at: CGPoint(x: f.midX, y: f.midY))
        Log.write("diagnose: clicked at \(f.midX), \(f.midY)")
        try? await Task.sleep(for: .seconds(1.2))
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == target.item.pid {
            guard let id = w[kCGWindowNumber as String] as? CGWindowID, !before.contains(id) else { continue }
            Log.write("diagnose: opened window \(id) layer \(w[kCGWindowLayer as String] ?? "?") bounds \(w[kCGWindowBounds as String] ?? "?") name \(w[kCGWindowName as String] ?? "-")")
        }
        await shot("pressed")
        for down in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .seconds(0.5))
    }

    static func shot(_ name: String, height: Int = 140) async {
        guard Capture.isAllowed,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
            Log.write("diagnose: no screenshot \(name) (screen recording \(Capture.isAllowed))")
            return
        }
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: 0, y: 0, width: CGFloat(display.width), height: CGFloat(height))
        config.width = display.width * 2
        config.height = height * 2
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: config) else {
            Log.write("diagnose: screenshot \(name) failed")
            return
        }
        let rep = NSBitmapImageRep(cgImage: image)
        let url = Log.url.deletingLastPathComponent().appendingPathComponent("menunest-\(name).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        Log.write("diagnose: screenshot \(url.path)")
    }

    /// Hide one app through MenuBarAgent, then show it again: `--hide <bundle id>`. A test item of
    /// MenuNest's own must stay meanwhile (it only does when MenuNest runs from /Applications).
    private static func hideTest(_ bundleID: String) async {
        func present() async -> Bool {
            await Task.detached { drawn() }.value.contains { $0.contains(bundleID) }
        }
        guard MenuBarHider.isAvailable else {
            Log.write("diagnose: MenuBarAgent's assessment mode isn't available here")
            return
        }
        let own = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        own.autosaveName = "MenuNest.Diagnose.Own"
        own.button?.title = "◆"
        let ownPID = getpid()
        func ownDrawn() async -> Bool {
            await Task.detached { MenuBarAgent.drawn().contains { $0.pid == ownPID } }.value
        }
        try? await Task.sleep(for: .seconds(1.5))
        Log.write("diagnose: own test item drawn before: \(await ownDrawn())")
        defer {
            NSStatusBar.system.removeStatusItem(own)
            for prefix in ["NSStatusItem Preferred Position ", "NSStatusItem Visible ", "NSStatusItem VisibleCC "] {
                UserDefaults.standard.removeObject(forKey: prefix + "MenuNest.Diagnose.Own")
            }
        }
        let hider = MenuBarHider()
        let clock = ContinuousClock()
        Log.write("diagnose: \(bundleID) drawn before: \(await present())")
        let t0 = clock.now
        hider.hide([bundleID])
        for _ in 0..<30 where await present() { try? await Task.sleep(for: .milliseconds(50)) }
        Log.write("diagnose: hidden after \(clock.now - t0): \(!(await present()))")
        Log.write("diagnose: own test item drawn while hiding: \(await ownDrawn())")
        let while_ = await Task.detached { MenuBarAgent.drawn().map { "\(NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier ?? "?")@\(Int($0.frame.minX))" } }.value
        Log.write("diagnose: drawn while hiding: \(while_.joined(separator: " "))")
        await shot("hidden")
        let t1 = clock.now
        hider.release()
        for _ in 0..<30 where !(await present()) { try? await Task.sleep(for: .milliseconds(50)) }
        Log.write("diagnose: back after \(clock.now - t1): \(await present())")
    }

    private static func steps() async {
        if let i = CommandLine.arguments.firstIndex(of: "--hide"), i + 1 < CommandLine.arguments.count {
            await hideTest(CommandLine.arguments[i + 1])
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--press"), i + 1 < CommandLine.arguments.count {
            await pressTest(CommandLine.arguments[i + 1])
            return
        }
        Log.write("diagnose: macOS \(ProcessInfo.processInfo.operatingSystemVersionString), AX \(AX.isTrusted), capture \(Capture.isAllowed)")
        for screen in NSScreen.screens {
            Log.write("diagnose: screen \(screen.localizedName) \(screen.frame) safeTop \(screen.safeAreaInsets.top) "
                + "left \(screen.auxiliaryTopLeftArea.map { "\($0)" } ?? "-") right \(screen.auxiliaryTopRightArea.map { "\($0)" } ?? "-")")
        }
        guard AX.isTrusted else {
            AX.requestTrust()
            return
        }
        await dump("now")
        await shot("now")
        // The pictures a group's bar would show, to ~/Library/Logs/menunest-picture-<n>.png.
        let found = await Task.detached { Scanner().scan() }.value.filter { $0.isDrawn && !$0.inOverflow && $0.item.isMovable }
        Capture.onStrip = { image, strip in
            let url = Log.url.deletingLastPathComponent().appendingPathComponent("menunest-strip.png")
            if let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) { try? png.write(to: url) }
            Log.write("diagnose: strip \(strip) as \(image.width)x\(image.height) at \(url.path)")
        }
        let pictures = await Capture.pictures(of: Dictionary(found.map { ($0.item.id, $0.item.frame) }, uniquingKeysWith: { a, _ in a }))
        for (n, (id, image)) in pictures.enumerated() {
            guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            let url = Log.url.deletingLastPathComponent().appendingPathComponent("menunest-picture-\(n).png")
            try? png.write(to: url)
            Log.write("diagnose: picture of \(id) at \(url.path)")
        }
    }
}
