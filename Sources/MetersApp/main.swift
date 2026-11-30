import AppKit
import ServiceManagement

// --demo: built-in sample numbers instead of the plans
// --open: open the panel once launched and print its window number and rectangles, for screencapture
// --appearance light|dark: force one
// --backdrop: a plain gradient behind the panel, for screenshots that show the glass without what is on screen
// --preview: with --demo, the panel in a window on the glass over that gradient, for the README
// --render DIR: draw the panel with the demo numbers into DIR/panel-light.png and panel-dark.png and quit (no glass);
// --render-live DIR: the same with the plans read live
// launch the app with `open`: run straight from an agent's shell, macOS files its menu bar item under that agent's app
let arguments = CommandLine.arguments
Launch.demo = arguments.contains("--demo") || arguments.contains("--render")
Launch.openPanel = arguments.contains("--open")
if let i = arguments.firstIndex(of: "--appearance"), i + 1 < arguments.count {
    Launch.appearance = arguments[i + 1] == "dark" ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
}
for flag in ["--render", "--render-live"] {
    if let i = arguments.firstIndex(of: flag), i + 1 < arguments.count {
        exit(Renderer.render(into: URL(fileURLWithPath: arguments[i + 1], isDirectory: true), live: flag == "--render-live") ? 0 : 1)
    }
}

// first launch only: the item's place, in points from the right edge of the menu bar, as macOS stores it when the item is
// command-dragged. New items otherwise land at the far left, where menu bar managers such as Hidden Bar hide them.
if UserDefaults.standard.object(forKey: "NSStatusItem Preferred Position Item-0") == nil {
    UserDefaults.standard.set(430, forKey: "NSStatusItem Preferred Position Item-0")
}

// start at login once installed; asked only once, so turning it off in System Settings sticks
let installed = ["/Applications/", NSHomeDirectory() + "/Applications/"].contains { Bundle.main.bundlePath.hasPrefix($0) }
if installed, !Launch.demo, !UserDefaults.standard.bool(forKey: "loginItemRegistered") {
    if (try? SMAppService.mainApp.register()) != nil {
        UserDefaults.standard.set(true, forKey: "loginItemRegistered")
    }
}

if arguments.contains("--backdrop") {
    Task { @MainActor in Backdrop.show() }
}
// --preview: the panel in a window over the backdrop; prints its rectangle with a margin, for screencapture -R
if arguments.contains("--preview") {
    Task { @MainActor in
        Backdrop.show()
        try? await Task.sleep(for: .seconds(1))
        if let frame = PreviewWindow.show(appearance: Launch.appearance), let screen = NSScreen.main {
            try? await Task.sleep(for: .seconds(1))
            print("preview-rect \(Int(frame.minX) - 40),\(Int(screen.frame.maxY - frame.maxY) - 40),\(Int(frame.width) + 80),\(Int(frame.height) + 80)")
            fflush(stdout)
        }
    }
}
if Launch.openPanel {
    // from launch, not from the menu bar label: a label hidden by a menu bar manager never runs its tasks
    Task { @MainActor in
        for _ in 0..<5 where PanelOpener.panelWindowNumber() == nil {
            try? await Task.sleep(for: .seconds(1.5))
            PanelOpener.open()
        }
        try? await Task.sleep(for: .seconds(1))
        if let number = PanelOpener.panelWindowNumber(), let window = NSApp.window(withWindowNumber: number), let screen = window.screen {
            // a region capture keeps the glass; a window capture draws it without what lies behind
            let frame = window.frame
            let top = screen.frame.maxY - frame.maxY
            print("panel-window \(number) level \(window.level.rawValue)")
            print("panel-rect \(Int(frame.minX) - 24),\(Int(top) - 24),\(Int(frame.width) + 48),\(Int(frame.height) + 48)")
            // the panel with a margin, from the menu bar's lower edge down, so no other menu bar item shows
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            print("panel-clean \(Int(frame.minX) - 28),\(Int(menuBar)),\(Int(frame.width) + 56),\(Int(top + frame.height - menuBar) + 28)")
            fflush(stdout)
        }
    }
}
MetersApp.main()
