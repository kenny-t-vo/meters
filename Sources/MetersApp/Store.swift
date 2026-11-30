import AppKit
import MetersCore
import Observation

@MainActor
@Observable
final class Store {
    private(set) var plans: [PlanUsage] = []
    /// plan id to message; a single failure while the plan's last numbers are on hand stays quiet
    private(set) var failures: [String: String] = [:]
    private(set) var running: [RunningTask] = []
    private(set) var updatedAt: Date?
    private(set) var refreshing = false
    private(set) var usingReset = false
    /// moves every 30 s so relative times redraw
    private(set) var now = Date()

    @ObservationIgnored private var failureGate = FailureGate()
    @ObservationIgnored private var refreshPending = false
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var publishedScan = 0
    @ObservationIgnored private var boundaryRefresh: Task<Void, Never>?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?

    init() {
        if Launch.demo {
            apply(Demo.snapshot())
        } else {
            if let cached = SnapshotCache().load() { merge(cached, previousScan: publishedScan) }
            startLive()
        }
        every(.seconds(30)) { $0.now = Date() }
    }

    func tasks(for plan: String) -> [RunningTask] {
        running.filter { $0.plan == plan }.sorted { $0.startedAt < $1.startedAt }
    }

    var hasResetCredit: Bool { plans.contains { !$0.resetCredits.isEmpty } }

    /// the demo's numbers, or a test snapshot
    func apply(_ snapshot: Snapshot) {
        plans = snapshot.plans
        failures = Dictionary(snapshot.failures.map { ($0.plan, $0.message) }, uniquingKeysWith: { a, _ in a })
        running = snapshot.running
        updatedAt = snapshot.takenAt
        now = Date()
    }

    func panelOpened() {
        guard !Launch.demo else { return }
        scanRunning()
        if let updatedAt, Date().timeIntervalSince(updatedAt) < 60 { return }
        Task {
            if !refreshing { await refresh() }
        }
    }

    func refresh() async {
        guard !Launch.demo else { return }
        if refreshing {
            refreshPending = true
            return
        }
        refreshing = true
        repeat {
            refreshPending = false
            let previousScan = publishedScan
            let snapshot = await Task.detached(priority: .utility) { await Meters.liveAndSave() }.value
            merge(snapshot, previousScan: previousScan)
        } while refreshPending
        refreshing = false
    }

    // MARK: live

    private func startLive() {
        Task { await refresh() }
        every(.seconds(300)) { store in Task { await store.refresh() } }
        every(.seconds(10)) { $0.scanRunning() }
        watchRunning()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task {
                    try? await Task.sleep(for: .seconds(5))
                    await self.refresh()
                }
            }
        }
    }

    private func every(_ interval: Duration, _ body: @escaping @MainActor (Store) -> Void) {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard let self else { return }
                body(self)
            }
        }
    }

    private func merge(_ snapshot: Snapshot, previousScan: Int) {
        var byId = Dictionary(plans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // a failed plan arrives with its cached numbers, so only the others count as read
        let failed = Set(snapshot.failures.map(\.plan))
        for plan in snapshot.plans {
            byId[plan.id] = plan
            if !failed.contains(plan.id) {
                failureGate.record(success: plan.id)
                failures[plan.id] = nil
            }
        }
        for failure in snapshot.failures {
            if byId[failure.plan] == nil {
                byId[failure.plan] = PlanUsage(id: failure.plan, name: failure.name, tier: nil, windows: [], fetchedAt: .distantPast)
            }
            if failureGate.record(failure: failure.plan, hasNumbers: byId[failure.plan]?.windows.isEmpty == false) {
                failures[failure.plan] = failure.message
            }
        }
        plans = Plans.readers.compactMap { byId[$0.id] }
        if publishedScan == previousScan { running = snapshot.running }
        updatedAt = snapshot.takenAt
        now = Date()
        scheduleBoundaryRefresh()
    }

    /// a read 30 s after the next window resets, so its bar empties on time
    private func scheduleBoundaryRefresh() {
        boundaryRefresh?.cancel()
        guard let next = Refresh.boundaryRefresh(after: plans.flatMap(\.windows), now: Date()) else { return }
        boundaryRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    private func scanRunning() {
        scanGeneration += 1
        let generation = scanGeneration
        Task {
            let tasks = await Task.detached(priority: .utility) { Running.scan() }.value
            guard generation == scanGeneration else { return }
            running = tasks
            publishedScan = generation
        }
    }

    /// the hooks write and delete marker files there; a change rescans at once
    private func watchRunning() {
        let folder = MetersPaths.running
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scanRunning() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    // MARK: resets

    /// Claude's resets are spent on claude.ai; Codex's through its app server, after a confirmation
    func use(_ credit: ResetCredit, of plan: PlanUsage) {
        if Launch.demo {
            let alert = NSAlert()
            alert.messageText = "No reset is spent in demo mode."
            NSApp.activate()
            alert.runModal()
            return
        }
        if let url = credit.useURL {
            NSWorkspace.shared.open(url)
            return
        }
        guard plan.id == "codex", !usingReset else { return }
        let alert = NSAlert()
        alert.messageText = "Use Codex's free reset?"
        let windows = plan.windows.map { "\($0.label) at \(Format.percent($0.used))" }.joined(separator: ", ")
        let expiry = credit.expiresAt.map { " Unused, it expires on \(Format.until($0))." } ?? ""
        alert.informativeText = "This resets Codex's usage now (\(windows)) and can't be undone.\(expiry)"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use Reset")
        NSApp.activate()
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        usingReset = true
        Task {
            let message: String
            do {
                switch try await CodexReader().useResetCredit(id: credit.id) {
                case .reset: message = "Codex's usage is reset."
                case .nothingToReset: message = "No Codex window can be reset yet."
                case .noCredit: message = "No reset is left on the account."
                case .alreadyRedeemed: message = "That reset was already used."
                }
            } catch {
                message = "Couldn't confirm the reset. The panel shows Codex's state as it is now."
            }
            usingReset = false
            let done = NSAlert()
            done.messageText = message
            NSApp.activate()
            done.runModal()
            await refresh()
        }
    }
}
