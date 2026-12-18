import AppKit
import MenuNestKit
import SwiftUI

/// Renders the README's pictures from the real views, with stand-in icons.
@MainActor
public enum Screenshots {
    /// A group's drop-down bar, in light and dark, to `<folder>/bar-light.png` and `bar-dark.png`.
    public static func render(into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let symbols = ["cloud", "lock.shield", "music.note", nil, "bolt.horizontal.circle", "timer", "externaldrive"]
        let cells = symbols.enumerated().map { n, symbol -> BarCell in
            guard let symbol else { return BarCell(id: "sep\(n)", kind: .separator) }
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
            image?.isTemplate = true
            return BarCell(id: symbol, kind: .item(ItemID(bundleID: "example.\(n)", name: ""), image: image, name: symbol))
        }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            // Two rows, to show a row break.
            let view = BarView(name: "Hidden", rows: [Array(cells[..<5]), Array(cells[5...])]) { _ in }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(appearance == .aqua ? Color(white: 0.96) : Color(white: 0.17)))
                .padding(12)
                .environment(\.colorScheme, appearance == .aqua ? .light : .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let cg = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { continue }
            try png.write(to: folder.appendingPathComponent("bar-\(name).png"))
        }
    }
}
