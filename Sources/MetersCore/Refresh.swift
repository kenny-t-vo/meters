import Foundation

public struct FailureGate {
    private var failures: [String: Int] = [:]

    public init() {}

    public mutating func record(success plan: String) {
        failures[plan] = nil
    }

    public mutating func record(failure plan: String, hasNumbers: Bool) -> Bool {
        failures[plan, default: 0] += 1
        return !hasNumbers || failures[plan, default: 0] >= 2
    }
}

public enum Refresh {
    public static func boundaryRefresh(after windows: [UsageWindow], now: Date) -> Date? {
        windows.compactMap { $0.resetsAt?.addingTimeInterval(30) }.filter { $0 > now }.min()
    }
}
