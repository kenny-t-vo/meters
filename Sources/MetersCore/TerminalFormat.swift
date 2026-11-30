import Foundation

public enum TerminalFormat {
    public static func text(_ snapshot: Snapshot) -> String {
        Plans.readers.compactMap { reader -> String? in
            let usage = snapshot.plans.first { $0.id == reader.id }
            let failure = snapshot.failures.first { $0.plan == reader.id }
            let tasks = snapshot.running.filter { $0.plan == reader.id }
            guard usage != nil || failure != nil || !tasks.isEmpty else { return nil }

            let name = usage?.name ?? failure?.name ?? reader.name
            var header = usage?.tier.map { name + "  " + $0 } ?? name
            if let usage, let failure {
                header += "  (\(failure.message); numbers from \(Format.timeOfRead(usage.fetchedAt)))"
            }
            var lines = [header]
            if usage == nil, let failure { lines.append("  " + failure.message) }
            if let usage {
                lines += windowLines(usage.windows, now: snapshot.takenAt)
                for credit in usage.resetCredits {
                    var line = "  Free reset ×\(credit.count)"
                    if let date = credit.expiresAt { line += ", until " + Format.until(date, now: snapshot.takenAt) }
                    lines.append(line)
                }
            }
            for task in tasks {
                lines.append("  ● \(task.title)  \(Format.elapsed(since: task.startedAt, now: snapshot.takenAt))")
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private static func windowLines(_ windows: [UsageWindow], now: Date) -> [String] {
        let labelWidth = windows.map(\.label.count).max() ?? 0
        var lines: [String] = []
        var pool: String?
        for window in windows {
            if window.pool != pool {
                pool = window.pool
                if let pool { lines.append("  " + pool) }
            }
            let label = window.label + String(repeating: " ", count: labelWidth - window.label.count)
            let percent = Format.percent(window.used)
            let padded = String(repeating: " ", count: 4 - percent.count) + percent
            let reset = Format.reset(window.resetsAt, now: now)
            let indent = pool == nil ? "  " : "    "
            lines.append(indent + label + "  " + padded + (reset.isEmpty ? "" : "  resets " + reset))
        }
        return lines
    }
}
