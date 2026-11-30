import Foundation
import Testing
@testable import MetersCore

private let now = Date(timeIntervalSince1970: 1795989600)
private let claudeFailure = PlanFailure(plan: "claude", name: "Claude", message: "Rate limited")

@Test func snapshotCacheMergesPlanNumbersWithoutSavingRunningWork() throws {
    let state = try TestState()
    defer { state.remove() }
    let cache = state.cache
    #expect(cache.load() == nil)
    let claude = usage("claude", at: now - 40.25, used: 0.55)
    let oldCodex = usage("codex", at: now - 30, used: 0.3)
    let antigravity = usage("antigravity", at: now - 15, used: 0.2)
    let currentCodex = usage("codex", at: now, used: 0.4)
    let running = RunningTask(id: "fixture", plan: "codex", kind: .session, title: "Fixture",
                              folder: nil, startedAt: now - 20, openURL: nil)
    let oldFailure = PlanFailure(plan: "zai", name: "Z.ai", message: "Not signed in")
    cache.save(Snapshot(plans: [claude, oldCodex, antigravity], failures: [oldFailure], running: [running], takenAt: now - 10))
    cache.save(Snapshot(plans: [currentCodex], failures: [claudeFailure], running: [running], takenAt: now))

    let saved = try #require(cache.load())
    #expect(saved.plans == [claude, currentCodex, antigravity])
    #expect(saved.failures == [claudeFailure])
    #expect(saved.takenAt == now)
    #expect(saved.running.isEmpty)
    let attributes = try FileManager.default.attributesOfItem(atPath: state.snapshot.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    let record = try jsonObject(Data(contentsOf: state.snapshot))
    #expect(record["running"] == nil)
}

@Test func freshRequestedPlansDoNotCallReaders() async throws {
    let state = try TestState()
    defer { state.remove() }
    let claude = usage("claude", at: now - 119)
    let codex = usage("codex", at: now - 121)
    state.cache.save(Snapshot(plans: [claude, codex], failures: [], running: [], takenAt: now - 1))
    let readers = [SnapshotReader(claude), SnapshotReader(codex)]

    let result = await Meters.cachedOrLive(plans: ["claude"], maxAge: 120, readers: readers, cache: state.cache, now: { now })
    #expect(result.plans == [claude])
    #expect(result.takenAt == now)
    #expect(await readers[0].reads == 0)
    #expect(await readers[1].reads == 0)
}

@Test(arguments: [true, false])
func staleOrMissingRequestedPlanReadsLiveAndKeepsFailedNumbers(stale: Bool) async throws {
    let state = try TestState()
    defer { state.remove() }
    let claude = usage("claude", at: now - 30, used: 0.7)
    let oldCodex = usage("codex", at: now - 120)
    let currentCodex = usage("codex", at: now, used: 0.4)
    state.cache.save(Snapshot(plans: stale ? [claude, oldCodex] : [claude], failures: [], running: [], takenAt: now - 1))
    let readers = [SnapshotReader(claude, error: .failed("Rate limited")), SnapshotReader(currentCodex)]

    let result = await Meters.cachedOrLive(plans: nil, maxAge: 120, readers: readers, cache: state.cache, now: { now })
    #expect(await readers[0].reads == 1)
    #expect(await readers[1].reads == 1)
    #expect(result.plans == [claude, currentCodex])
    #expect(result.failures == [claudeFailure])
    #expect(state.cache.load()?.plans == result.plans)
    #expect(state.cache.load()?.failures == result.failures)
}

@Test func commandLineUsesFreshCacheUnlessLiveIsRequested() throws {
    let state = try TestState()
    defer { state.remove() }
    let currentTime = Date()
    let claude = usage("claude", at: currentTime, used: 0.55)
    state.cache.save(Snapshot(plans: [claude], failures: [], running: [], takenAt: currentTime))
    try Data("\(currentTime.timeIntervalSince1970 + 600)\n".utf8).write(to: state.blockFile)

    func run(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = Bundle.module.bundleURL.deletingLastPathComponent().appending(path: "meters")
        process.arguments = arguments + ["claude"]
        var environment = ProcessInfo.processInfo.environment
        environment["METERS_STATE_DIR"] = state.directory.path
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return data
    }

    #expect(String(decoding: try run([]), as: UTF8.self).hasPrefix("Claude\n  Weekly   55%\n"))
    let markerDirectory = state.directory.appending(path: "running", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: markerDirectory, withIntermediateDirectories: false)
    let marker = RunningMarker(plan: "claude", sessionID: "cache-fixture", started: currentTime.timeIntervalSince1970, pid: 1)
    try JSONEncoder().encode(marker).write(to: markerDirectory.appending(path: "claude-cache-fixture.json"))
    let cached = try MetersJSON.decoder.decode(Snapshot.self, from: run(["--json"]))
    #expect(cached.plans.map(\.id) == ["claude"])
    #expect(cached.failures.isEmpty)
    #expect(cached.running.contains { $0.id == "claude:cache-fixture" })
    let live = try MetersJSON.decoder.decode(Snapshot.self, from: run(["--live", "--json"]))
    #expect(live.plans == cached.plans)
    #expect(live.failures == [claudeFailure])
    #expect(state.cache.load()?.failures == [claudeFailure])
}

private func usage(_ id: String, at fetchedAt: Date, used: Double = 0.5) -> PlanUsage {
    PlanUsage(id: id, name: id.capitalized, tier: nil, windows: [
        UsageWindow(id: "weekly", label: "Weekly", used: used, resetsAt: nil, length: 604800),
    ], fetchedAt: fetchedAt)
}

private actor SnapshotReader: PlanReader {
    nonisolated let id: String
    nonisolated let name: String
    private let usage: PlanUsage
    private let error: PlanError?
    private(set) var reads = 0

    init(_ usage: PlanUsage, error: PlanError? = nil) {
        id = usage.id
        name = usage.name
        self.usage = usage
        self.error = error
    }

    func read() throws -> PlanUsage {
        reads += 1
        if let error { throw error }
        return usage
    }
}

struct TestState {
    let directory: URL

    init() throws {
        let parent = ProcessInfo.processInfo.environment["METERS_STATE_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        directory = parent.appending(path: "meters-tests-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var snapshot: URL { directory.appending(path: "snapshot.json") }
    var cache: SnapshotCache { SnapshotCache(file: snapshot) }
    var blockFile: URL { directory.appending(path: "claude-blocked-until") }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}
