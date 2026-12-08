import Foundation

public struct ClaudeReader: PlanReader {
    public let id = "claude"
    public let name = "Claude"

    fileprivate let keychain: KeychainRead
    fileprivate let fetch: Fetch
    fileprivate let now: @Sendable () -> Date
    fileprivate let version: @Sendable () -> String
    fileprivate let blockedUntilFile: URL
    private let state: ClaudeState

    public init() {
        self.init(keychain: Services.keychain, fetch: Services.get, state: Self.liveState)
    }

    fileprivate init(
        keychain: @escaping KeychainRead,
        fetch: @escaping Fetch,
        now: @escaping @Sendable () -> Date = Date.init,
        version: @escaping @Sendable () -> String = Self.cliVersion,
        stateDirectory: URL = MetersPaths.state,
        state: ClaudeState
    ) {
        self.keychain = keychain
        self.fetch = fetch
        self.now = now
        self.version = version
        self.blockedUntilFile = stateDirectory.appending(path: "claude-blocked-until")
        self.state = state
    }

    init(
        keychain: @escaping KeychainRead,
        fetch: @escaping Fetch,
        now: @escaping @Sendable () -> Date = Date.init,
        version: @escaping @Sendable () -> String = Self.cliVersion,
        stateDirectory: URL = MetersPaths.state
    ) {
        self.init(keychain: keychain, fetch: fetch, now: now, version: version, stateDirectory: stateDirectory,
                  state: ClaudeState())
    }

    public func read() async throws -> PlanUsage { try await state.read(self) }

    private static let liveState = ClaudeState()

    private static func cliVersion() -> String {
        let path = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/claude").path
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return "2.1.332" }
        return URL(fileURLWithPath: target).lastPathComponent
    }

    static func parse(_ data: Data, tier: String? = nil, now: Date = Date()) throws -> PlanUsage {
        let body = try jsonObject(data)
        let fields: [(String, String, String?)] = [
            ("five_hour", "five_hour", nil), ("seven_day", "weekly_all", nil),
            ("seven_day_opus", "weekly_scoped", "Opus"), ("seven_day_sonnet", "weekly_scoped", "Sonnet"),
        ]
        let limits = body["limits"] as? [Any]
        guard limits != nil || fields.contains(where: { body[$0.0] != nil }) else {
            throw PlanError.failed("Claude usage: unrecognised response")
        }
        let windows: [UsageWindow]
        if let limits, !limits.isEmpty {
            windows = limits.compactMap { entry -> UsageWindow? in
                guard let limit = entry as? [String: Any],
                      let kind = limit["kind"] as? String, let percent = limit["percent"] as? Double else { return nil }
                let scope = limit["scope"] as? [String: Any]
                let model = scope?["model"] as? [String: Any]
                return window(kind: kind, scope: model?["display_name"] as? String, percent: percent,
                              resetsAt: sourceDate(limit["resets_at"]))
            }.sorted { order($0) < order($1) }
        } else {
            windows = fields.compactMap { field, kind, scope in
                guard let limit = body[field] as? [String: Any],
                      let percent = limit["utilization"] as? Double else { return nil }
                return window(kind: kind, scope: scope, percent: percent, resetsAt: sourceDate(limit["resets_at"]))
            }
        }
        return PlanUsage(id: "claude", name: "Claude", tier: tier, windows: windows,
                         resetCredits: credits(body["cedar_ember"], now: now), fetchedAt: now)
    }

    private static func order(_ window: UsageWindow) -> Int {
        if window.id == "five-hour" { return 0 }
        return window.scope == nil ? 1 : 2
    }

    private static func window(kind: String, scope: String?, percent: Double, resetsAt: Date?) -> UsageWindow? {
        switch kind {
        case "five_hour", "session":
            return WindowDuration(minutes: 300).window(used: percent / 100, resetsAt: resetsAt)
        case "weekly_all":
            return WindowDuration(minutes: 10080).window(used: percent / 100, resetsAt: resetsAt)
        case "weekly_scoped":
            guard let scope, !scope.isEmpty else { return nil }
            return UsageWindow(id: "weekly-" + scope.lowercased(), label: scope, scope: scope,
                               used: fraction(percent / 100), resetsAt: resetsAt, length: 604800)
        default:
            return nil
        }
    }

    private static func credits(_ inventory: Any?, now: Date) -> [ResetCredit] {
        guard let inventory = inventory as? [String: Any], jsonBool(inventory["eligible"]) == true,
              let grants = inventory["grants"] as? [Any] else { return [] }
        return grants.compactMap { value in
            guard let grant = value as? [String: Any], jsonBool(grant["paused"]) == false,
                  let id = grant["id"] as? String, let title = grant["label"] as? String,
                  jsonBool(grant["resets_left"]) == nil, let count = grant["resets_left"] as? Int, count > 0,
                  let startsAt = sourceDate(grant["starts_at"]), startsAt <= now,
                  let endsAt = sourceDate(grant["ends_at"]), now < endsAt else { return nil }
            return ResetCredit(id: id, title: title, count: count, expiresAt: endsAt,
                               useURL: URL(string: "https://claude.ai/settings/usage"))
        }
    }
}

private actor ClaudeState {
    private var blockedUntil: Date?
    private var tier: String?
    private var inFlight: Task<PlanUsage, Error>?

    func read(_ reader: ClaudeReader) async throws -> PlanUsage {
        if let inFlight { return try await inFlight.value }
        let request = Task { try await readUsage(reader) }
        inFlight = request
        defer { inFlight = nil }
        return try await request.value
    }

    private func readUsage(_ reader: ClaudeReader) async throws -> PlanUsage {
        try checkBlock(reader)
        guard let credentials = try await reader.keychain("Claude Code-credentials", NSUserName()) else {
            throw PlanError.notSignedIn("Claude Code")
        }
        let login = try jsonObject(Data(credentials.utf8))
        // an ended sign-in leaves accessToken and refreshToken empty, expiresAt 0 and loginEnded "time_limit"
        guard let oauth = login["claudeAiOauth"] as? [String: Any], oauth["loginEnded"] == nil,
              let token = oauth["accessToken"] as? String, !token.isEmpty else {
            throw PlanError.signInEnded
        }
        guard let expiration = epochDate(oauth["expiresAt"], scale: 1000) else {
            throw PlanError.failed("Invalid Claude credentials")
        }
        guard expiration.timeIntervalSince(reader.now()) > 60 else { throw PlanError.signInExpired }

        let headers = [
            "Authorization": "Bearer " + token, "anthropic-beta": "oauth-2025-04-20",
            "Accept": "application/json", "User-Agent": "claude-cli/\(reader.version()) (external, cli)",
        ]
        let base = "https://api.anthropic.com/api/oauth/"
        var response = try await fetch(base + "usage?cedar_ember=1", headers, reader)
        // codexbar (mit): usage without the reset inventory on older oauth surfaces
        if response.status == 400 || (response.status == 403 && !String(decoding: response.body, as: UTF8.self).contains("user:profile")) {
            response = try await fetch(base + "usage", headers, reader)
        }
        guard response.status == 200 else { throw PlanError.failed("Claude usage: HTTP \(response.status)") }

        var usage = try ClaudeReader.parse(response.body, now: reader.now())
        if tier == nil, let profile = try? await fetch(base + "profile", headers, reader), profile.status == 200,
           let object = try? jsonObject(profile.body), let organization = object["organization"] as? [String: Any] {
            tier = organization["plan_display_name"] as? String
        }
        usage.tier = tier
        usage.fetchedAt = reader.now()
        return usage
    }

    private func fetch(_ url: String, _ headers: [String: String], _ reader: ClaudeReader) async throws -> HTTPResponse {
        try checkBlock(reader)
        let response = try await reader.fetch(URL(string: url)!, headers)
        if response.status == 429 {
            let now = reader.now()
            let until = response.retryAfter.flatMap { Self.retryDate($0, now: now) } ?? now.addingTimeInterval(300)
            let file = reader.blockedUntilFile
            blockedUntil = StateFile.withWriteLock(for: file) {
                let latest = max(until, latestBlock(file))
                StateFile.replace(file, with: Data("\(latest.timeIntervalSince1970)\n".utf8))
                return latest
            } ?? max(until, latestBlock(file))
            throw PlanError.failed("Rate limited")
        }
        return response
    }

    private func checkBlock(_ reader: ClaudeReader) throws {
        let until = latestBlock(reader.blockedUntilFile)
        blockedUntil = until
        if reader.now() < until { throw PlanError.failed("Rate limited") }
    }

    private func latestBlock(_ file: URL) -> Date {
        let inMemory = blockedUntil ?? .distantPast
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let seconds = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), seconds.isFinite else {
            return inMemory
        }
        return max(inMemory, Date(timeIntervalSince1970: seconds))
    }

    private static func retryDate(_ header: String, now: Date) -> Date? {
        let value = header.trimmingCharacters(in: .whitespaces)
        if let seconds = Double(value), seconds.isFinite, seconds >= 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.date(from: value)
    }
}
