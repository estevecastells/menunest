import AppKit
import ObjectiveC

/// Hides apps' menu bar items through MenuBarAgent, the process that draws the menu bar since
/// macOS 26.
///
/// MenuBarAgent has an assessment mode, the one exam apps use: while a process holds the mode's
/// assertion, only the apps the assertion allows have items in the menu bar. MenuNest allows every
/// running app except the ones it hides, and every system item (Control Center's modules, the
/// clock), and takes a new assertion whenever that list changes. Hiding works per app: macOS has
/// no way to hide one item of an app and keep another.
///
/// MenuBarAgent looks the allowed apps up through Launch Services, so MenuNest's own icons only
/// stay when MenuNest runs from where it's installed (/Applications), not from a build folder.
/// The assertion ends with MenuNest's process, so a crash or a forced quit can't leave items
/// hidden.
@MainActor
public final class MenuBarHider {
    public static var isAvailable: Bool { MenuBarAssertion.isAvailable }

    /// The apps hidden now.
    public private(set) var hidden: Set<String> = []
    private var allowed: Set<String> = []
    private var assertion: NSObject?

    public init() {}

    /// Hide exactly these apps' items; an empty set shows everything. Cheap to call again with the
    /// same apps: it only takes a new assertion when an app launched or quit since.
    public func hide(_ bundleIDs: Set<String>) {
        guard Self.isAvailable else { return }
        let own = Bundle.main.bundleIdentifier
        let hiding = bundleIDs.subtracting([own].compactMap { $0 })
        guard !hiding.isEmpty else {
            release()
            return
        }
        var allowing = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)).subtracting(hiding)
        if let own { allowing.insert(own) }
        guard hiding != hidden || allowing != allowed || assertion == nil,
              let new = MenuBarAssertion.activate(allowing: allowing.sorted()) else { return }
        // The new assertion is in place before the old one goes, so nothing hidden flashes up.
        assertion.map(MenuBarAssertion.invalidate)
        assertion = new
        hidden = hiding
        allowed = allowing
        Log.write("hider: hiding \(hiding.sorted().joined(separator: ", "))")
    }

    /// Show every item again.
    public func release() {
        guard let assertion else { return }
        MenuBarAssertion.invalidate(assertion)
        self.assertion = nil
        hidden = []
        allowed = []
        Log.write("hider: showing everything")
    }
}

/// MenuBarAgent's assessment-mode assertion. The classes are private
/// (MenuBarClientCore), so they are looked up at run time and `isAvailable` is false where they
/// don't exist.
enum MenuBarAssertion {
    static let isAvailable: Bool = {
        guard dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore", RTLD_NOW) != nil,
              let config = NSClassFromString("MBAssessmentModeConfiguration"),
              let assertion = NSClassFromString("MBAssessmentModeAssertion") else { return false }
        return class_getInstanceMethod(config, initSelector) != nil
            && class_getInstanceMethod(assertion, activateSelector) != nil
    }()

    private static let initSelector = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
    private static let activateSelector = NSSelectorFromString("activateWithConfiguration:completionHandler:")
    private static let invalidateSelector = NSSelectorFromString("invalidate")
    /// System items are numbered; all are allowed, so Apple's own items stay.
    private static let systemItems = NSArray(array: (0..<512).map { NSNumber(value: $0) })

    static func invalidate(_ assertion: NSObject) {
        _ = assertion.perform(invalidateSelector)
    }

    static func activate(allowing: [String]) -> NSObject? {
        guard isAvailable,
              let configClass = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type,
              let assertionClass = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type,
              let initMethod = class_getInstanceMethod(configClass, initSelector),
              let activateMethod = class_getInstanceMethod(assertionClass, activateSelector),
              let allocated = configClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { return nil }

        typealias Init = @convention(c) (AnyObject, Selector, NSArray, NSArray) -> Unmanaged<AnyObject>?
        let initialize = unsafeBitCast(method_getImplementation(initMethod), to: Init.self)
        guard let config = initialize(allocated, initSelector, systemItems, NSArray(array: allowing))?
            .takeRetainedValue() else { return nil }

        typealias Activate = @convention(c) (AnyObject, Selector, AnyObject, @escaping @convention(block) (NSError?) -> Void) -> Void
        let activate = unsafeBitCast(method_getImplementation(activateMethod), to: Activate.self)
        let assertion = assertionClass.init()
        activate(assertion, activateSelector, config) { error in
            if let error { Log.write("hider: MenuBarAgent refused: \(error.localizedDescription)") }
        }
        return assertion
    }
}
