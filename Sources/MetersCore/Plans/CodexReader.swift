import Foundation

public struct CodexReader: PlanReader {
    public let id = "codex"
    public let name = "Codex"

    private let executable: URL?
    private let now: @Sendable () -> Date

    public init(executable: URL? = nil) {
        self.init(executable: executable, now: Date.init)
    }

    init(executable: URL?, now: @escaping @Sendable () -> Date) {
        self.executable = executable
        self.now = now
    }

    public func read() async throws -> PlanUsage {
        let data = try await request("account/rateLimits/read")
        return try Self.parse(data, now: now())
    }

    public func useResetCredit(id: String?) async throws -> ResetOutcome {
        let data = try await request("account/rateLimitResetCredit/consume", creditID: id)
        let result = try Self.result(data)
        guard let outcome = result["outcome"] as? String, let parsed = ResetOutcome(rawValue: outcome) else {
            throw PlanError.failed("Invalid Codex reset outcome")
        }
        return parsed
    }

    private func request(_ method: String, creditID: String? = nil) async throws -> Data {
        try await Subprocess.onQueue {
            let executable = try executable ?? Services.executable("codex")
            let rpc = try JSONRPC(executable: executable, arguments: ["-s", "read-only", "-a", "never", "app-server", "--listen", "stdio://"])
            defer { rpc.stop() }
            try rpc.send("initialize", id: 0, params: ["clientInfo": ["name": "meters", "title": "Meters", "version": "0.1"]])
            _ = try rpc.response(id: 0, timeout: 8)
            try rpc.send("initialized")
            if method == "account/rateLimitResetCredit/consume" {
                var params = ["idempotencyKey": UUID().uuidString]
                params["creditId"] = creditID
                try rpc.send(method, id: 1, params: params)
            } else {
                try rpc.send(method, id: 1)
            }
            return try rpc.response(id: 1, timeout: 5)
        }
    }

    private static func result(_ data: Data) throws -> [String: Any] {
        guard let result = try jsonObject(data)["result"] as? [String: Any] else {
            throw PlanError.failed("Invalid Codex response")
        }
        return result
    }

    static func parse(_ data: Data, now: Date = Date()) throws -> PlanUsage {
        let result = try result(data)
        guard result["rateLimits"] != nil || result["primary"] != nil || result["secondary"] != nil else {
            throw PlanError.failed("Codex usage: unrecognised response")
        }
        let limits = result["rateLimits"] as? [String: Any] ?? result
        let windows = ["primary", "secondary"].compactMap { field -> UsageWindow? in
            guard let window = limits[field] as? [String: Any], let used = window["usedPercent"] as? Double,
                  let minutes = window["windowDurationMins"] as? Int, minutes > 0 else { return nil }
            return WindowDuration(minutes: minutes).window(used: used / 100, resetsAt: epochDate(window["resetsAt"]))
        }.sorted { ($0.length ?? 0) < ($1.length ?? 0) }

        let inventory = result["rateLimitResetCredits"] as? [String: Any]
        let credits = (inventory?["credits"] as? [Any] ?? []).compactMap { item -> ResetCredit? in
            guard let credit = item as? [String: Any], credit["status"] as? String == "available",
                  let id = credit["id"] as? String, let title = credit["title"] as? String else { return nil }
            return ResetCredit(id: id, title: title, expiresAt: epochDate(credit["expiresAt"]))
        }
        return PlanUsage(id: "codex", name: "Codex", tier: tier(limits["planType"] ?? result["planType"]),
                         windows: windows, resetCredits: credits, fetchedAt: now)
    }

    private static func tier(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        switch value.lowercased() {
        case "prolite", "pro_lite", "pro-lite": return "Pro Lite"
        default: return value.split(whereSeparator: { $0 == "_" || $0 == "-" || $0.isWhitespace })
                .map { $0.capitalized }.joined(separator: " ")
        }
    }
}
