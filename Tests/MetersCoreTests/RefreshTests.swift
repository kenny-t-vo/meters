import Foundation
import Testing
@testable import MetersCore

@Test func failureGateShowsOnSecondFailureWithNumbersAndResetsOnSuccess() {
    var gate = FailureGate()
    func failure(_ plan: String, hasNumbers: Bool = true) -> Bool {
        gate.record(failure: plan, hasNumbers: hasNumbers)
    }
    #expect(!failure("codex"))
    #expect(failure("claude", hasNumbers: false))
    #expect(!failure("zai"))
    #expect(failure("codex"))
    #expect(failure("codex"))
    gate.record(success: "codex")
    #expect(!failure("codex"))
    #expect(failure("zai"))
}

@Test func boundaryRefreshUsesEarliestResetPlusThirtySecondsEvenDuringGrace() {
    let reset = Date(timeIntervalSince1970: 1795989600)
    func window(_ date: Date?) -> UsageWindow {
        UsageWindow(id: "window", label: "Window", used: 0.5, resetsAt: date, length: 300)
    }
    let windows = [window(reset.addingTimeInterval(60)), window(nil), window(reset),
                   window(reset.addingTimeInterval(-60))]
    let first = reset.addingTimeInterval(30)
    #expect(Refresh.boundaryRefresh(after: windows, now: reset.addingTimeInterval(-10)) == first)
    #expect(Refresh.boundaryRefresh(after: windows, now: reset.addingTimeInterval(29)) == first)
    #expect(Refresh.boundaryRefresh(after: windows, now: first) == reset.addingTimeInterval(90))
    #expect(Refresh.boundaryRefresh(after: windows, now: reset.addingTimeInterval(90)) == nil)
}
