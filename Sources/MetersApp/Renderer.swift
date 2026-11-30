import AppKit
import SwiftUI

/// draws the panel off screen at 2x, over the window background colour instead of glass
@MainActor
enum Renderer {
    /// live: read the plans first (up to 30 s) instead of the demo numbers
    static func render(into folder: URL, live: Bool) -> Bool {
        _ = NSApplication.shared
        let store = Store()
        let deadline = Date() + 30
        while live, store.updatedAt == nil || store.refreshing, Date() < deadline {
            RunLoop.main.run(until: Date() + 0.1)
        }
        var ok = true
        for (name, scheme, appearance) in [("light", ColorScheme.light, NSAppearance.Name.aqua), ("dark", .dark, .darkAqua)] {
            NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                let view = Panel(store: store)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                    ok = false
                    return
                }
                do {
                    try png.write(to: folder.appending(path: "panel-\(name).png"))
                } catch {
                    ok = false
                }
            }
        }
        for dot in [false, true] {
            let icon = BarIcon.image(dot: dot)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(icon.size.width * 4), pixelsHigh: Int(icon.size.height * 4),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = icon.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.white.setFill()
            NSRect(origin: .zero, size: icon.size).fill()
            icon.draw(in: NSRect(origin: .zero, size: icon.size))
            NSGraphicsContext.restoreGraphicsState()
            do {
                try rep.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "icon\(dot ? "-dot" : "").png"))
            } catch {
                ok = false
            }
        }
        return ok
    }
}
