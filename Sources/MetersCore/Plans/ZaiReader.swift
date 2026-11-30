import Foundation

public struct ZaiReader: PlanReader {
    public let id = "zai"
    public let name = "Z.ai"

    private let keychain: KeychainRead
    private let fetch: Fetch
    private let now: @Sendable () -> Date

    public init() { self.init(keychain: Services.keychain, fetch: Services.get) }

    init(keychain: @escaping KeychainRead, fetch: @escaping Fetch, now: @escaping @Sendable () -> Date = Date.init) {
        self.keychain = keychain
        self.fetch = fetch
        self.now = now
    }

    public func read() async throws -> PlanUsage {
        guard let key = try await keychain("zai-api-key", nil), !key.isEmpty else {
            throw PlanError.notSignedIn("zai-api-key")
        }
        let response = try await fetch(URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!,
                                       ["Authorization": key, "Accept-Language": "en-US,en"])
        guard response.status == 200 else {
            throw PlanError.failed("Z.ai quota: HTTP \(response.status)")
        }
        return try Self.parse(response.body, now: now())
    }

    static func parse(_ data: Data, now: Date = Date()) throws -> PlanUsage {
        let body = try jsonObject(data)
        guard let code = body["code"] as? Int, jsonBool(body["code"]) == nil else {
            throw PlanError.failed("Invalid Z.ai quota")
        }
        guard code == 200, jsonBool(body["success"]) == true else {
            throw PlanError.failed("Z.ai quota: code \(code)")
        }
        guard let quota = body["data"] as? [String: Any], let limits = quota["limits"] as? [Any] else {
            throw PlanError.failed("Invalid Z.ai quota")
        }
        let windows = limits.compactMap { item -> UsageWindow? in
            guard let limit = item as? [String: Any],
                  let type = limit["type"] as? String, ["CREDIT_LIMIT", "TOKENS_LIMIT"].contains(type),
                  let unit = limit["unit"] as? Int, let number = limit["number"] as? Int, number > 0,
                  let unitMinutes = minutesByUnit[unit] else { return nil }
            let (minutes, overflow) = number.multipliedReportingOverflow(by: unitMinutes)
            guard !overflow else { return nil }

            let used: Double
            if let usage = limit["usage"] as? Double, usage > 0 {
                let remaining = limit["remaining"] as? Double ?? usage
                let current = limit["currentValue"] as? Double ?? 0
                used = max(usage - remaining, current) / usage
            } else {
                guard let percent = limit["percentage"] as? Double else { return nil }
                used = percent / 100
            }

            let duration = WindowDuration(minutes: minutes)
            var reset = epochDate(limit["nextResetTime"], scale: 1000)
            if minutes == 300, let date = reset, date.timeIntervalSince(now) > duration.seconds + 60 {
                reset = nil
            }
            return duration.window(used: used, resetsAt: reset)
        }.sorted { ($0.length ?? 0) < ($1.length ?? 0) }
        return PlanUsage(id: "zai", name: "Z.ai", tier: (quota["level"] as? String)?.capitalized,
                         windows: windows, fetchedAt: now)
    }

    // codexbar (mit), zai.js: quota units in minutes
    private static let minutesByUnit = [1: 1440, 3: 60, 5: 1, 6: 10080]
}
