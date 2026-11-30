import Foundation
import Testing
@testable import MetersCore

@Test func terminalText() throws {
    let now = Date(timeIntervalSince1970: 1795989600)
    let expires = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12)))
    let snapshot = Snapshot(plans: [
        PlanUsage(id: "antigravity", name: "Antigravity", tier: nil, windows: [
            UsageWindow(id: "gemini-five-hour", label: "5-hour", pool: "Gemini", used: 0.26, resetsAt: nil, length: 18000),
            UsageWindow(id: "gemini-weekly", label: "Weekly", pool: "Gemini", used: 0.10, resetsAt: nil, length: 604800),
            UsageWindow(id: "claude-and-gpt-weekly", label: "Weekly", pool: "Claude and GPT", used: 0, resetsAt: nil, length: 604800),
        ], fetchedAt: now),
        PlanUsage(id: "claude", name: "Claude", tier: "Ultra", windows: [
            UsageWindow(id: "weekly", label: "Weekly", used: 0.79, resetsAt: now + 7200, length: 604800),
            UsageWindow(id: "weekly-fable", label: "Fable", scope: "Fable", used: 1, resetsAt: now + 1800, length: 604800),
        ], resetCredits: [ResetCredit(id: "fixture", title: "Full reset", expiresAt: expires)], fetchedAt: now),
    ], failures: [PlanFailure(plan: "codex", name: "Codex", message: "Not signed in")], running: [
        RunningTask(id: "claude:fixture", plan: "claude", kind: .session, title: "Agent plans menu bar widget",
                    folder: nil, startedAt: now - 840, openURL: nil),
    ], takenAt: now)

    let expected = """
        Claude  Ultra
          Weekly   79%  resets 2h
          Fable   100%  resets 30m
          Free reset ×1, until 26 Dec
          ● Agent plans menu bar widget  14m

        Codex
          Not signed in

        Antigravity
          Gemini
            5-hour   26%
            Weekly   10%
          Claude and GPT
            Weekly    0%
        """
    #expect(TerminalFormat.text(snapshot) == expected)
}

@Test func terminalTextShowsFailureAndTimeOnHeaderWithCachedNumbers() throws {
    let fetchedAt = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29,
                                                                            hour: 14, minute: 5, second: 45)))
    let usage = PlanUsage(id: "claude", name: "Claude", tier: nil, windows: [
        UsageWindow(id: "weekly", label: "Weekly", used: 0.79, resetsAt: nil, length: 604800),
    ], fetchedAt: fetchedAt)
    let failure = PlanFailure(plan: "claude", name: "Claude", message: "Rate limited")
    let snapshot = Snapshot(plans: [usage], failures: [failure], running: [], takenAt: fetchedAt + 300)

    #expect(TerminalFormat.text(snapshot) == "Claude  (Rate limited; numbers from 14:05)\n  Weekly   79%")
}
