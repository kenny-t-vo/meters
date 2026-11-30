import AppKit
import MetersCore
import SwiftUI

@MainActor
enum Launch {
    static var demo = false
    static var openPanel = false
    static var appearance: NSAppearance?
}

struct MetersApp: App {
    @State private var store = Store()

    var body: some Scene {
        MenuBarExtra {
            Panel(store: store)
        } label: {
            BarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

/// opens the panel the way a click on the menu bar item does, for screenshots
@MainActor
enum PanelOpener {
    /// also prints the menu bar item's rectangle in screencapture -R's top-left coordinates
    static func open() {
        for window in NSApp.windows {
            if let button = statusButton(in: window.contentView) {
                if let screen = window.screen {
                    let frame = window.frame
                    let top = screen.frame.maxY - frame.maxY
                    print("status-item \(Int(frame.minX)),\(Int(top)),\(Int(frame.width)),\(Int(frame.height))")
                    fflush(stdout)
                }
                button.performClick(nil)
                return
            }
        }
    }

    /// the panel's window number, once it is on screen
    static func panelWindowNumber() -> Int? {
        NSApp.windows.first { $0.isVisible && !$0.className.contains("StatusBar") && $0.frame.height > 60 && $0 !== Backdrop.window }?
            .windowNumber
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for sub in view.subviews {
            if let button = statusButton(in: sub) { return button }
        }
        return nil
    }
}

/// a plain window under the panel's corner of the screen, for screenshots
@MainActor
enum Backdrop {
    static func show() {
        guard let screen = NSScreen.main else { return }
        let size = NSSize(width: 720, height: 760)
        let frame = NSRect(x: screen.visibleFrame.maxX - size.width, y: screen.visibleFrame.maxY - size.height,
                           width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .floating
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        let gradient = CAGradientLayer()
        gradient.frame = view.bounds
        gradient.colors = [NSColor(calibratedRed: 0.36, green: 0.52, blue: 0.78, alpha: 1).cgColor,
                           NSColor(calibratedRed: 0.62, green: 0.48, blue: 0.74, alpha: 1).cgColor,
                           NSColor(calibratedRed: 0.93, green: 0.62, blue: 0.55, alpha: 1).cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        view.layer?.addSublayer(gradient)
        window.contentView = view
        window.orderFrontRegardless()
        Backdrop.window = window
    }

    private(set) static var window: NSWindow?
}

/// the panel's view in an ordinary window on the system glass, over the backdrop, for README screenshots: a menu bar
/// panel closes as soon as another app takes a click, a window does not
@MainActor
enum PreviewWindow {
    static func show(appearance: NSAppearance?) -> NSRect? {
        guard let screen = NSScreen.main else { return nil }
        let store = Store()
        let hosting = NSHostingView(rootView: Panel(store: store))
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        let glass = NSGlassEffectView(frame: hosting.frame)
        glass.cornerRadius = 18
        glass.contentView = hosting
        let frame = NSRect(x: screen.visibleFrame.maxX - size.width - 120, y: screen.visibleFrame.maxY - size.height - 120,
                           width: size.width, height: size.height)
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.appearance = appearance
        window.contentView = glass
        window.orderFrontRegardless()
        shown = window
        return frame
    }

    private static var shown: NSWindow?
}
