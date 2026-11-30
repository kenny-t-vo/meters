import Foundation

public struct SnapshotCache: Sendable {
    private let file: URL

    public init() { self.init(file: MetersPaths.snapshot) }

    init(file: URL) { self.file = file }

    public func load() -> Snapshot? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return (try? JSONDecoder().decode(Entry.self, from: data))?.snapshot
    }

    @discardableResult
    public func save(_ snapshot: Snapshot) -> Snapshot {
        StateFile.withWriteLock(for: file) {
            let entry = merged(snapshot)
            if let data = try? JSONEncoder().encode(entry) { StateFile.replace(file, with: data) }
            return entry.snapshot
        } ?? merged(snapshot).snapshot
    }

    private func merged(_ snapshot: Snapshot) -> Entry {
        var plans = load()?.plans ?? []
        let failed = Set(snapshot.failures.map(\.plan))
        for plan in snapshot.plans where !failed.contains(plan.id) {
            if let index = plans.firstIndex(where: { $0.id == plan.id }) {
                plans[index] = plan
            } else {
                plans.append(plan)
            }
        }
        return Entry(plans: plans, failures: snapshot.failures, takenAt: snapshot.takenAt)
    }

    private struct Entry: Codable {
        let plans: [PlanUsage]
        let failures: [PlanFailure]
        let takenAt: Date

        var snapshot: Snapshot { Snapshot(plans: plans, failures: failures, running: [], takenAt: takenAt) }
    }
}
