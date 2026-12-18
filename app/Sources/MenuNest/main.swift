import AppKit
import MenuNestKit
import MenuNestUI
import ServiceManagement

// Diagnostics and uninstall, without starting the app:
//   MenuNest.app/Contents/MacOS/MenuNest --scan                 list the menu bar items it finds
//   MenuNest.app/Contents/MacOS/MenuNest --login-item-status
//   MenuNest.app/Contents/MacOS/MenuNest --remove-login-item
// For development, with the app (run them with `open -n MenuNest.app --args …`):
//   --diagnose [--hide <bundle id>]   log what the scanner and MenuBarAgent see, take screenshots,
//                                     and optionally hide one app for a second
//   --self-test <bundle id>           open that app's group, then its item, then press Escape
//   --apply                           apply the saved layout to the menu bar after launch
//   --diagnose --press <bundle id>    click that app's item where it is drawn, log what opens
let args = CommandLine.arguments
if args.contains("--scan") {
    guard AX.isTrusted else {
        print("needs Accessibility access (System Settings › Privacy & Security › Accessibility)")
        exit(1)
    }
    for found in Scanner().scan() {
        let f = found.item.frame
        print(String(format: "%7.0f %4.0f  %@  %@%@", f.minX, f.width, found.item.id.description,
                     found.item.displayName, found.ownIdentifier.map { "  [own \($0)]" } ?? ""))
    }
    exit(0)
}
if args.contains("--login-item-status") {
    let names: [SMAppService.Status: String] = [
        .enabled: "enabled", .notRegistered: "not registered",
        .requiresApproval: "requires approval in System Settings › Login Items", .notFound: "not found",
    ]
    print("open at login: \(names[SMAppService.mainApp.status] ?? "unknown")")
    exit(0)
}
if args.contains("--remove-login-item") {
    try? SMAppService.mainApp.unregister()
    exit(0)
}

// One copy at a time: two would fight over the menu bar.
if !args.contains("--diagnose"), let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() }) {
    print("MenuNest is already running")
    exit(0)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.trim()
        Log.write("MenuNest \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") started")
        if CommandLine.arguments.contains("--diagnose") {
            Diagnose.run()
            return
        }
        model = AppModel()
        if let i = CommandLine.arguments.firstIndex(of: "--self-test"), i + 1 < CommandLine.arguments.count {
            model?.selfTest(CommandLine.arguments[i + 1])
        }
        if CommandLine.arguments.contains("--apply") { model?.applyAfterLaunch() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.prepareToQuit()
        Log.write("quit")
        Log.flush()
        return .terminateNow
    }

    /// Opening the app again (from Finder or Spotlight) shows the layout window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.openEditor()
        return false
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
