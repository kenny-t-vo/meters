import Foundation

public enum Plans {
    public static let readers: [any PlanReader] = [ClaudeReader(), CodexReader(), AntigravityReader(), ZaiReader()]
}

public enum Meters {
    public static func snapshot(plans: [String]? = nil) async -> Snapshot {
        await snapshot(plans: plans, readers: selectedReaders(plans, from: Plans.readers), now: Date.init)
    }

    public static func cachedOrLive(plans: [String]? = nil, maxAge: TimeInterval = 120) async -> Snapshot {
        await cachedOrLive(plans: plans, maxAge: maxAge, readers: Plans.readers, cache: SnapshotCache(), now: Date.init)
    }

    public static func liveAndSave(plans: [String]? = nil) async -> Snapshot {
        await liveAndSave(plans: plans, readers: selectedReaders(plans, from: Plans.readers),
                          cache: SnapshotCache(), now: Date.init)
    }

    static func cachedOrLive(plans: [String]?, maxAge: TimeInterval, readers: [any PlanReader],
                             cache: SnapshotCache, now: @Sendable () -> Date) async -> Snapshot {
        let readers = selectedReaders(plans, from: readers)
        if let cached = cache.load() {
            let takenAt = now()
            let usage = orderedPlans(cached.plans, readers: readers)
            if usage.count == readers.count, usage.allSatisfy({ takenAt.timeIntervalSince($0.fetchedAt) < maxAge }) {
                let failures = cached.failures.filter { failure in readers.contains { $0.id == failure.plan } }
                return Snapshot(plans: usage, failures: failures, running: runningTasks(plans: plans, now: takenAt),
                                takenAt: takenAt)
            }
        }
        return await liveAndSave(plans: plans, readers: readers, cache: cache, now: now)
    }

    private static func liveAndSave(plans: [String]?, readers: [any PlanReader], cache: SnapshotCache,
                                    now: @Sendable () -> Date) async -> Snapshot {
        var live = await snapshot(plans: plans, readers: readers, now: now)
        let saved = cache.save(live)
        live.plans = orderedPlans(saved.plans, readers: readers)
        return live
    }

    private static func selectedReaders(_ plans: [String]?, from readers: [any PlanReader]) -> [any PlanReader] {
        readers.filter { plans?.contains($0.id) ?? true }
    }

    private static func orderedPlans(_ usage: [PlanUsage], readers: [any PlanReader]) -> [PlanUsage] {
        readers.compactMap { reader in usage.first { $0.id == reader.id } }
    }

    private static func runningTasks(plans: [String]?, now: Date) -> [RunningTask] {
        Running.scan(now: now).filter { plans?.contains($0.plan) ?? true }
    }

    private static func snapshot(plans: [String]?, readers: [any PlanReader], now: @Sendable () -> Date) async -> Snapshot {
        let scanAt = now()
        async let running = runningTasks(plans: plans, now: scanAt)
        let readings = await withTaskGroup(of: (Int, Reading).self, returning: [Reading].self) { group in
            for (index, reader) in readers.enumerated() {
                group.addTask {
                    do {
                        return (index, .usage(try await reader.read()))
                    } catch {
                        return (index, .failure(PlanFailure(plan: reader.id, name: reader.name, message: error.localizedDescription)))
                    }
                }
            }
            var results: [(Int, Reading)] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
        var usage: [PlanUsage] = []
        var failures: [PlanFailure] = []
        for reading in readings {
            switch reading {
            case .usage(let plan): usage.append(plan)
            case .failure(let failure): failures.append(failure)
            }
        }
        let tasks = await running
        return Snapshot(plans: usage, failures: failures, running: tasks, takenAt: now())
    }

    private enum Reading: Sendable {
        case usage(PlanUsage)
        case failure(PlanFailure)
    }
}
