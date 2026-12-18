import AppKit
import ScreenCaptureKit

/// Pictures of menu bar items, for the groups' bars and the layout window.
///
/// The system draws every item into the menu bar itself, so an item can only be captured while it
/// is on the screen: when it sits in the menu bar, or while a group's items are shown for a
/// click. Pictures are kept and reused while the item is hidden, and saved between launches.
public enum Capture {
    /// Whether MenuNest may capture the screen (System Settings → Privacy & Security → Screen
    /// & System Audio Recording).
    public static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// For diagnosing: called with each menu bar strip captured, and its global frame.
    @MainActor public static var onStrip: ((CGImage, CGRect) -> Void)?

    public static func requestAccess() {
        _ = CGRequestScreenCaptureAccess()
    }

    /// Capture the menu bar strip of the display containing `frames`, and cut out each frame.
    /// Frames are global, top-left origin. Frames off the display are skipped.
    @MainActor
    public static func pictures(of frames: [ItemID: CGRect]) async -> [ItemID: NSImage] {
        guard isAllowed, !frames.isEmpty else { return [:] }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return [:] }
        var out: [ItemID: NSImage] = [:]
        for display in content.displays {
            let bounds = CGDisplayBounds(display.displayID)
            let onThis = frames.filter { bounds.contains(CGPoint(x: $0.value.midX, y: $0.value.midY)) && $0.value.minX >= bounds.minX }
            guard !onThis.isEmpty else { continue }
            // Whole points: ScreenCaptureKit rounds a fractional height up and keeps the aspect
            // ratio, which squeezes the picture sideways.
            let strip = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width.rounded(.up),
                               height: (onThis.values.map(\.maxY).max()! - bounds.minY).rounded(.up))
            let scale = NSScreen.screens.first { $0.displayID == display.displayID }?.backingScaleFactor ?? 2
            // The menu bar window alone, without the wallpaper behind it: since macOS 26 the bar is
            // see-through, so this gives the icons on a clear background. Otherwise the display
            // without MenuNest's own windows (the groups' bars).
            let bar = content.windows.first {
                $0.title == "Menubar" && $0.isOnScreen && $0.frame.minY == bounds.minY && abs($0.frame.minX - bounds.minX) < 1
            }
            let filter = bar.map { SCContentFilter(desktopIndependentWindow: $0) }
                ?? SCContentFilter(display: display, excludingWindows: content.windows.filter { $0.owningApplication?.processID == getpid() })
            let config = SCStreamConfiguration()
            config.backgroundColor = .clear
            config.ignoreShadowsSingleWindow = true
            config.sourceRect = CGRect(x: strip.minX - bounds.minX, y: 0, width: strip.width, height: strip.height)
            config.width = Int(strip.width * scale)
            config.height = Int(strip.height * scale)
            config.showsCursor = false
            config.captureResolution = .best
            // Two shots a moment apart. MenuBarAgent gives an item's final place before it has
            // finished sliding the icons there, so a picture only counts if both shots agree.
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { continue }
            try? await Task.sleep(for: .milliseconds(150))
            guard let again = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { continue }
            onStrip?(again, strip)
            for (id, frame) in onThis {
                let crop = CGRect(x: (frame.minX - strip.minX) * scale, y: (frame.minY - strip.minY) * scale,
                                  width: frame.width * scale, height: frame.height * scale).integral
                // Nothing drawn there (the item went meanwhile), or still moving: keep the
                // picture there was.
                guard let cut = again.cropping(to: crop), let first = image.cropping(to: crop),
                      settled(first, cut), let picture = picture(cut, size: frame.size) else { continue }
                out[id] = picture
            }
        }
        return out
    }

    /// Whether two shots of the same place show the same thing: at most 2% of the pixels differ
    /// noticeably (an icon that animates a little still counts; one sliding past does not).
    public static func settled(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height, a.width > 0, a.height > 0,
              let pa = rgba(a), let pb = rgba(b) else { return false }
        var differing = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            var most = 0
            for c in 0..<4 { most = max(most, abs(Int(pa[i + c]) - Int(pb[i + c]))) }
            if most > 32 { differing += 1 }
        }
        return differing * 50 <= a.width * a.height
    }

    private static func rgba(_ image: CGImage) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? data : nil
    }

    // MARK: Saved pictures

    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("io.github.estevecastells.menunest/pictures-4", isDirectory: true)

    /// Pictures taken by earlier versions, with the wallpaper behind them or cut in the wrong place.
    public static func removeOldPictures() {
        for old in ["pictures", "pictures-2", "pictures-3"] {
            try? FileManager.default.removeItem(at: folder.deletingLastPathComponent().appendingPathComponent(old))
        }
    }

    static func file(for id: ItemID) -> URL {
        let key = "\(id.bundleID)\u{1F}\(id.name)"
        let safe = Data(key.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent(safe + ".png")
    }

    public static func save(_ images: [ItemID: NSImage]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (id, image) in images {
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: file(for: id), options: .atomic)
        }
    }

    public static func load(_ ids: [ItemID]) -> [ItemID: NSImage] {
        var out: [ItemID: NSImage] = [:]
        for id in ids {
            guard let data = try? Data(contentsOf: file(for: id)), let rep = NSBitmapImageRep(data: data) else { continue }
            guard let cg = rep.cgImage,
                  let picture = picture(cg, size: NSSize(width: CGFloat(rep.pixelsWide) / 2, height: CGFloat(rep.pixelsHigh) / 2)) else { continue }
            out[id] = picture
        }
        return out
    }
}

extension Capture {
    /// A one-colour icon is drawn by the menu bar in black or white to suit the wallpaper, which
    /// needn't suit a group's bar: it becomes a template image, drawn in the bar's text colour.
    /// Coloured icons keep their colours. Nil when the picture is empty.
    static func picture(_ cg: CGImage, size: NSSize) -> NSImage? {
        let look = look(of: cg)
        guard look.visible else { return nil }
        let image = NSImage(cgImage: cg, size: size)
        image.isTemplate = look.monochrome
        return image
    }

    /// Whether anything shows in the picture, and whether all of it is one colour (greys).
    public static func look(of cg: CGImage) -> (visible: Bool, monochrome: Bool) {
        let width = cg.width, height = cg.height
        guard width > 0, height > 0 else { return (false, false) }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return (false, false) }
        var opaque = 0
        var monochrome = true
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[i + 3])
            guard alpha > 40 else { continue }
            opaque += 1
            // Premultiplied, so compare the channels' spread against the alpha.
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            if (max(r, g, b) - min(r, g, b)) * 255 / alpha > 40 { monochrome = false }
        }
        return (opaque > 0, opaque > 0 && monochrome)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
