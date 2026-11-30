import Foundation
import MetersCore

/// sample numbers with times relative to launch, for --demo and screenshots
enum Demo {
    static func snapshot(now: Date = Date()) -> Snapshot {
        let minute: TimeInterval = 60, hour: TimeInterval = 3600, day: TimeInterval = 86_400
        let plans = [
            PlanUsage(id: "claude", name: "Claude", tier: "Ultra", windows: [
                UsageWindow(id: "weekly", label: "Weekly", used: 0.79, resetsAt: now + 2 * day + 20 * hour, length: 7 * day),
                UsageWindow(id: "weekly-fable", label: "Fable", scope: "Fable", used: 0.97, resetsAt: now + 2 * day + 20 * hour, length: 7 * day),
            ], fetchedAt: now),
            PlanUsage(id: "codex", name: "Codex", tier: "Pro Lite", windows: [
                UsageWindow(id: "weekly", label: "Weekly", used: 0.58, resetsAt: now + 1 * day + 1 * hour, length: 7 * day),
            ], resetCredits: [ResetCredit(id: "demo", title: "Full reset", expiresAt: now + 26 * day)], fetchedAt: now),
            PlanUsage(id: "antigravity", name: "Antigravity", tier: nil, windows: [
                UsageWindow(id: "gemini-five-hour", label: "5-hour", pool: "Gemini", used: 0.26, resetsAt: now + 3 * hour + 50 * minute, length: 5 * hour),
                UsageWindow(id: "gemini-weekly", label: "Weekly", pool: "Gemini", used: 0.10, resetsAt: now + 3 * day + 20 * hour, length: 7 * day),
                UsageWindow(id: "claude-gpt-five-hour", label: "5-hour", pool: "Claude and GPT", used: 0, resetsAt: nil, length: 5 * hour),
                UsageWindow(id: "claude-gpt-weekly", label: "Weekly", pool: "Claude and GPT", used: 0, resetsAt: nil, length: 7 * day),
            ], fetchedAt: now),
            PlanUsage(id: "zai", name: "Z.ai", tier: "Lite", windows: [
                UsageWindow(id: "five-hour", label: "5-hour", used: 0, resetsAt: nil, length: 5 * hour),
                UsageWindow(id: "weekly", label: "Weekly", used: 0.14, resetsAt: now + 7 * hour + 15 * minute, length: 7 * day),
            ], fetchedAt: now),
        ]
        let running = [
            RunningTask(id: "claude:demo", plan: "claude", kind: .session, title: "Refactor the settings parser",
                        folder: nil, startedAt: now - 52 * minute, openURL: URL(string: "claude://claude.ai/epitaxy/demo")),
            RunningTask(id: "claude:demo2", plan: "claude", kind: .session, title: "Release notes for 0.2",
                        folder: nil, startedAt: now - 9 * minute, openURL: URL(string: "claude://claude.ai/epitaxy/demo2")),
            RunningTask(id: "worker:1", plan: "codex", kind: .worker, title: "codex-worker · api-tests",
                        folder: nil, startedAt: now - 4 * minute, openURL: nil),
        ]
        return Snapshot(plans: plans, failures: [], running: running, takenAt: now - 90)
    }
}
