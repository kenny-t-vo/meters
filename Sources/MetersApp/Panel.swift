import AppKit
import MetersCore
import SwiftUI

struct Panel: View {
    let store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // one grid for every plan, so labels, bars, percentages and reset times share columns down the panel
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(Array(store.plans.enumerated()), id: \.element.id) { index, plan in
                    if index > 0 {
                        GridRow {
                            Divider().gridCellColumns(4)
                        }
                        .padding(.vertical, 3)
                    }
                    PlanRows(store: store, plan: plan, tasks: store.tasks(for: plan.id), failure: store.failures[plan.id], now: store.now)
                }
            }
            .padding(16)
            Footer(store: store)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .frame(width: 320)
        .onAppear { store.panelOpened() }
    }
}

/// a plan's header, windows, pool captions and running work, as rows of the panel's grid
struct PlanRows: View {
    let store: Store
    let plan: PlanUsage
    let tasks: [RunningTask]
    let failure: String?
    let now: Date

    var body: some View {
        GridRow {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(plan.name)
                    .font(.system(size: 13, weight: .semibold))
                    .help(plan.tier.map { "\(plan.name) \($0)" } ?? plan.name)
                Spacer(minLength: 8)
                if let failure {
                    Text(failure).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1).truncationMode(.tail)
                        .help(failure)
                } else if pools.isEmpty, tasks.isEmpty {
                    Text("Unused").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                ForEach(plan.resetCredits) { credit in
                    ResetButton(plan: plan, credit: credit, store: store)
                }
            }
            .gridCellColumns(4)
        }
        ForEach(pools, id: \.name) { pool in
            if pools.count > 1, let name = pool.name {
                GridRow {
                    Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.top, pool.name == pools.first?.name ? 0 : 4)
                        .gridCellColumns(4)
                }
            }
            ForEach(pool.windows) { window in
                WindowRow(window: window, pool: pools.count > 1 ? nil : pool.name, now: now)
                    .opacity(failure == nil ? 1 : 0.5)
            }
        }
        ForEach(tasks) { task in
            GridRow {
                TaskRow(task: task, now: now).gridCellColumns(4)
            }
        }
    }

    /// started windows in source order, grouped by pool; a window that has not started (nothing used, no reset time) says nothing
    private var pools: [(name: String?, windows: [UsageWindow])] {
        var result: [(name: String?, windows: [UsageWindow])] = []
        for window in plan.windows where window.used > 0 || window.resetsAt != nil {
            if let i = result.firstIndex(where: { $0.name == window.pool }) {
                result[i].windows.append(window)
            } else {
                result.append((window.pool, [window]))
            }
        }
        return result
    }
}

struct WindowRow: View {
    let window: UsageWindow
    /// the pool's name for the tooltip when its caption is not shown
    let pool: String?
    let now: Date

    var body: some View {
        GridRow {
            Text(window.label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            UsageBar(used: window.used, elapsed: window.elapsed(now: now), tint: Shade.of(window, now: now))
                .frame(maxWidth: .infinity)
            Text(Format.percent(window.used))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .gridColumnAlignment(.trailing)
            Text(reset)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
        }
        .help(help)
    }

    /// "in 3h 57m" under a day, "Wed 13:00" beyond
    private var reset: String {
        guard let resetsAt = window.resetsAt else { return "" }
        let text = Format.reset(resetsAt, now: now)
        return resetsAt.timeIntervalSince(now) < 86_400 && text != "now" ? "in " + text : text
    }

    private var help: String {
        var parts = [pool.map { "\($0) \(window.label.lowercased())" } ?? window.label, "\(Format.percent(window.used)) used"]
        if let elapsed = window.elapsed(now: now) {
            parts.append("\(Format.percent(elapsed)) of the window's time gone")
        }
        if let resetsAt = window.resetsAt { parts.append("resets \(Format.resetLong(resetsAt))") }
        return parts.joined(separator: " · ")
    }
}

/// a bar's fill colour: red near the end of a window, orange while usage runs ahead of the window's time near the top
enum Shade {
    static func of(_ window: UsageWindow, now: Date) -> Color {
        if window.used >= 0.95 { return .red }
        if let elapsed = window.elapsed(now: now) {
            if window.used >= 0.75, window.used > elapsed + 0.05 { return .orange }
        } else if window.used >= 0.85 {
            return .orange
        }
        return .primary.opacity(0.7)
    }
}

/// the fill is the share used; the 2 pt gap cut through the bar is where the window's time stands
struct UsageBar: View {
    let used: Double
    let elapsed: Double?
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.13))
                if used > 0 {
                    Capsule().fill(tint).frame(width: max(width * min(used, 1), 6))
                }
                // left out within 6 pt of either end, where it would cut a cap
                if let elapsed, width * elapsed > 6, width * elapsed < width - 6 {
                    Rectangle()
                        .frame(width: 2)
                        .offset(x: width * elapsed - 1)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
        }
        .frame(height: 6)
    }
}

struct TaskRow: View {
    let task: RunningTask
    let now: Date
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(.green).frame(width: 5, height: 5).frame(width: 10)
            Text(task.title).lineLimit(1).truncationMode(.tail)
            Text(Format.elapsed(since: task.startedAt, now: now))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .padding(.vertical, 1)
        .padding(.horizontal, 5)
        .background {
            if hovering, task.openURL != nil {
                ConcentricRectangle().fill(.quaternary)
            }
        }
        .padding(.horizontal, -5)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            if let url = task.openURL { NSWorkspace.shared.open(url) }
        }
        .help(task.openURL == nil ? "\(task.title), running \(Format.elapsed(since: task.startedAt, now: now))" : "Open \(task.title)")
    }
}

/// a saved reset, on its plan's header line
struct ResetButton: View {
    let plan: PlanUsage
    let credit: ResetCredit
    let store: Store

    var body: some View {
        Button {
            store.use(credit, of: plan)
        } label: {
            Label(text, systemImage: "arrow.counterclockwise").font(.system(size: 11))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .disabled(store.usingReset)
        .help(credit.useURL == nil ? "\(credit.title): click to use it" : "\(credit.title): opens \(credit.useURL?.host() ?? "the web") to use it")
    }

    private var text: String {
        let count = credit.count > 1 ? "\(credit.count) free resets" : "Free reset"
        return credit.expiresAt.map { "\(count) · \(Format.until($0))" } ?? count
    }
}

struct Footer: View {
    let store: Store

    var body: some View {
        HStack(spacing: 8) {
            if store.refreshing {
                ProgressView().controlSize(.mini)
            } else if let stale {
                Text(stale).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("Refresh") { Task { await store.refresh() } }
                    .keyboardShortcut("r")
                Divider()
                Button("Quit Meters") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Refresh or quit")
        }
        .frame(height: 16)
    }

    /// shown once the numbers are older than the 5-minute refresh, or a plan's last read failed
    private var stale: String? {
        guard let at = store.updatedAt else { return "Not read yet" }
        let age = store.now.timeIntervalSince(at)
        guard age > 360 || !store.failures.isEmpty else { return nil }
        return "Updated \(Format.elapsed(since: at, now: store.now)) ago"
    }
}

/// the menu bar glyph on a fixed 20 x 16 pt canvas, with a dot at its top right while a free reset is waiting
@MainActor
enum BarIcon {
    static func image(dot: Bool) -> NSImage {
        let symbol = NSImage(systemSymbolName: "gauge.with.needle", accessibilityDescription: "Meters")!
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))!
        let size = NSSize(width: 20, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            let origin = NSPoint(x: ((size.width - 3) - symbol.size.width) / 2, y: (size.height - symbol.size.height) / 2)
            symbol.draw(in: NSRect(origin: origin, size: symbol.size))
            if dot {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: size.width - 4, y: size.height - 4, width: 3.5, height: 3.5)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct BarLabel: View {
    let store: Store

    var body: some View {
        HStack(spacing: 2) {
            Image(nsImage: BarIcon.image(dot: store.hasResetCredit))
            if !store.running.isEmpty {
                Text("\(store.running.count)").monospacedDigit()
            }
        }
        .task {
            if let appearance = Launch.appearance { NSApp.appearance = appearance }
        }
    }
}
