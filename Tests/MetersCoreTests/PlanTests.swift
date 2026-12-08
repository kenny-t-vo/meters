import Foundation
import Testing
@testable import MetersCore

private let now = Date(timeIntervalSince1970: 1795989600)

private func fixtureURL(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
}

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: fixtureURL(name))
}

private func date(_ value: String) throws -> Date {
    try Date.ISO8601FormatStyle().parse(value)
}

@Test func usageParsersRejectUnknownShapesButAcceptEmptyWindows() throws {
    #expect(throws: PlanError.failed("Claude usage: unrecognised response")) {
        try ClaudeReader.parse(Data(#"{"limits":null,"unrelated":true}"#.utf8), now: now)
    }
    #expect(try ClaudeReader.parse(Data(#"{"seven_day_opus":null}"#.utf8), now: now).windows.isEmpty)
    #expect(try ClaudeReader.parse(Data(#"{"limits":[]}"#.utf8), now: now).windows.isEmpty)
    #expect(throws: PlanError.failed("Codex usage: unrecognised response")) {
        try CodexReader.parse(Data(#"{"result":{"planType":"pro"}}"#.utf8), now: now)
    }
    #expect(try CodexReader.parse(Data(#"{"result":{"secondary":null}}"#.utf8), now: now).windows.isEmpty)
    #expect(try CodexReader.parse(Data(#"{"result":{"rateLimits":{"primary":null,"secondary":null}}}"#.utf8),
                                  now: now).windows.isEmpty)
}

@Test func claudeWindows() throws {
    let usage = try ClaudeReader.parse(fixture("claude-usage.json"), now: now)
    #expect(usage.windows.map(\.id) == ["weekly", "weekly-fable"])
    let weekly = try #require(usage.windows.first)
    let fable = try #require(usage.windows.last)
    #expect(weekly.label == "Weekly")
    #expect(weekly.used == 0.79)
    #expect(fable.label == "Fable")
    #expect(fable.scope == "Fable")
    #expect(fable.used == 0.97)
    #expect(weekly.length == 604800)
    #expect(fable.length == 604800)
    let reset = try date("2026-12-02T18:00:00Z")
    #expect(weekly.resetsAt == reset.addingTimeInterval(0.090168))
    #expect(fable.resetsAt == reset.addingTimeInterval(0.090345))
    #expect(usage.resetCredits.isEmpty)
}

@Test func claudeLegacyWindows() throws {
    let data = Data("""
        {"five_hour":{"utilization":8,"resets_at":"2026-11-30T03:00:00+02:00"},
         "seven_day":{"utilization":79},"seven_day_opus":{"utilization":24},
         "seven_day_sonnet":{"utilization":9}}
        """.utf8)
    let usage = try ClaudeReader.parse(data, now: now)
    #expect(usage.windows.map(\.id) == ["five-hour", "weekly", "weekly-opus", "weekly-sonnet"])
    #expect(usage.windows.map(\.used) == [0.08, 0.79, 0.24, 0.09])
    #expect(usage.windows.map(\.length) == [18000, 604800, 604800, 604800])
    #expect(usage.windows.first?.resetsAt == (try date("2026-11-30T01:00:00Z")))
}

@Test func claudeCredit() throws {
    let data = try fixture("claude-usage-cedar.json")
    #expect(try ClaudeReader.parse(data, now: now).resetCredits.isEmpty)
    let (body, inventory, grants) = try cedar(data)
    var edited = grants
    edited[0]["resets_left"] = 1
    let usage = try ClaudeReader.parse(cedarData(body, inventory, edited), now: now)
    let credit = try #require(usage.resetCredits.first)
    #expect(usage.resetCredits.count == 1)
    #expect(credit.id == "full-reset-2611")
    #expect(credit.title == "One full limit reset (November 2026)")
    #expect(credit.count == 1)
    #expect(credit.expiresAt == (try date("2026-12-10T22:00:00Z")))
    #expect(credit.useURL?.absoluteString == "https://claude.ai/settings/usage")
}

@Test(arguments: ["paused", "upcoming", "ended", "ineligible", "malformed", "boolean count", "numeric pause"])
func claudeUnavailableCredit(reason: String) throws {
    var (body, inventory, grants) = try cedar(fixture("claude-usage-cedar.json"))
    grants[0]["resets_left"] = 1
    switch reason {
    case "paused": grants[0]["paused"] = true
    case "upcoming": grants[0]["starts_at"] = "2026-12-01T00:00:00Z"
    case "ended": grants[0]["ends_at"] = "2026-11-28T00:00:00Z"
    case "ineligible": inventory["eligible"] = false
    case "boolean count": grants[0]["resets_left"] = true
    case "numeric pause": grants[0]["paused"] = 0
    default: grants[0]["ends_at"] = "unreadable"
    }
    let usage = try ClaudeReader.parse(cedarData(body, inventory, grants), now: now)
    #expect(usage.resetCredits.isEmpty)
}

private func cedar(_ data: Data) throws -> ([String: Any], [String: Any], [[String: Any]]) {
    let body = try jsonObject(data)
    let inventory = try #require(body["cedar_ember"] as? [String: Any])
    let grants = try #require(inventory["grants"] as? [[String: Any]])
    return (body, inventory, grants)
}

private func cedarData(_ body: [String: Any], _ inventory: [String: Any], _ grants: [[String: Any]]) throws -> Data {
    var body = body
    var inventory = inventory
    inventory["grants"] = grants
    body["cedar_ember"] = inventory
    return try JSONSerialization.data(withJSONObject: body)
}

@Test func claudeExpiredToken() async throws {
    let state = try TestState()
    defer { state.remove() }
    for secondsLeft in [-1.0, 60.0] {
        let expiresAt = (now.timeIntervalSince1970 + secondsLeft) * 1000
        let reader = ClaudeReader(keychain: { service, account in
            #expect(service == "Claude Code-credentials")
            #expect(account == NSUserName())
            return #"{"claudeAiOauth":{"accessToken":"fixture","expiresAt":\#(expiresAt)}}"#
        }, fetch: { _, _ in
            Issue.record("Expired credentials must not send a request")
            throw PlanError.failed("Unexpected request")
        }, now: { now }, stateDirectory: state.directory)
        await #expect(throws: PlanError.signInExpired) { try await reader.read() }
    }
}

@Test func claudeEndedSignIn() async throws {
    let state = try TestState()
    defer { state.remove() }
    let ended = #"{"mcpOAuth":{},"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0,"loginEnded":"time_limit"}}"#
    for credentials in [ended, #"{"mcpOAuth":{}}"#] {
        let reader = ClaudeReader(keychain: { _, _ in credentials }, fetch: { _, _ in
            Issue.record("An ended sign-in must not send a request")
            throw PlanError.failed("Unexpected request")
        }, now: { now }, stateDirectory: state.directory)
        await #expect(throws: PlanError.signInEnded) { try await reader.read() }
    }
}

@Test func claudeRateLimitBlocksSubsequentReads() async throws {
    let state = try TestState()
    defer { state.remove() }
    let server = ClaudeStub([HTTPResponse(status: 429, body: Data(), retryAfter: "20"),
                            HTTPResponse(status: 429, body: Data())])
    let clock = TestClock(now)
    let reader = ClaudeReader(keychain: { _, _ in claudeLogin },
                              fetch: { try await server.fetch($0, $1) }, now: clock.read, stateDirectory: state.directory)
    let expected = PlanError.failed("Rate limited")
    await #expect(throws: expected) { try await reader.read() }
    let otherReader = ClaudeReader(keychain: { _, _ in claudeLogin },
                                   fetch: { try await server.fetch($0, $1) }, now: clock.read, stateDirectory: state.directory)
    clock.advance(19)
    await #expect(throws: expected) { try await reader.read() }
    await #expect(throws: expected) { try await otherReader.read() }
    #expect(await server.requests.count == 1)
    clock.advance(1)
    await #expect(throws: expected) { try await reader.read() }
    clock.advance(299)
    await #expect(throws: expected) { try await reader.read() }
    #expect(await server.requests.count == 2)
}

@Test func claudeRateLimitNeverShortensAnotherReadersBlock() async throws {
    let state = try TestState()
    defer { state.remove() }
    let expected = PlanError.failed("Rate limited")
    let otherReader = ClaudeReader(keychain: { _, _ in claudeLogin }, fetch: { _, _ in
        HTTPResponse(status: 429, body: Data(), retryAfter: "Sun, 29 Nov 2026 23:00:00 GMT")
    }, now: { now }, stateDirectory: state.directory)
    let reader = ClaudeReader(keychain: { _, _ in claudeLogin }, fetch: { _, _ in
        await #expect(throws: expected) { try await otherReader.read() }
        return HTTPResponse(status: 429, body: Data(), retryAfter: "20")
    }, now: { now }, stateDirectory: state.directory)

    await #expect(throws: expected) { try await reader.read() }
    let text = try String(contentsOf: state.blockFile, encoding: .utf8)
    let later = try date("2026-11-29T23:00:00Z")
    #expect(Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) == later.timeIntervalSince1970)
}

@Test func claudeFallbackAndTierCache() async throws {
    let state = try TestState()
    defer { state.remove() }
    let fixtureBody = try fixture("claude-usage.json")
    let server = ClaudeStub([HTTPResponse(status: 403, body: Data("surface".utf8)),
                            HTTPResponse(status: 200, body: fixtureBody),
                            HTTPResponse(status: 200, body: Data(#"{"organization":{"plan_display_name":"Ultra"}}"#.utf8)),
                            HTTPResponse(status: 200, body: fixtureBody)])
    let reader = ClaudeReader(keychain: { _, _ in claudeLogin }, fetch: { try await server.fetch($0, $1) },
                              now: { now }, version: { "9.8.7" }, stateDirectory: state.directory)
    #expect(try await reader.read().tier == "Ultra")
    #expect(try await reader.read().tier == "Ultra")
    let requests = await server.requests
    #expect(requests.map { $0.url.path } == ["/api/oauth/usage", "/api/oauth/usage", "/api/oauth/profile", "/api/oauth/usage"])
    #expect(requests.map { $0.url.query() } == ["cedar_ember=1", nil, nil, "cedar_ember=1"])
    #expect(requests.allSatisfy { $0.headers == ["Authorization": "Bearer fixture", "anthropic-beta": "oauth-2025-04-20",
                                              "Accept": "application/json", "User-Agent": "claude-cli/9.8.7 (external, cli)"] })
}

private let claudeLogin = #"{"claudeAiOauth":{"accessToken":"fixture","expiresAt":\#((now.timeIntervalSince1970 + 7200) * 1000)}}"#

private actor ClaudeStub {
    struct Request: Sendable {
        var url: URL
        var headers: [String: String]
    }

    var requests: [Request] = []
    var responses: [HTTPResponse]

    init(_ responses: [HTTPResponse]) { self.responses = responses }

    func fetch(_ url: URL, _ headers: [String: String]) throws -> HTTPResponse {
        requests.append(Request(url: url, headers: headers))
        guard !responses.isEmpty else { throw PlanError.failed("Unexpected request") }
        return responses.removeFirst()
    }
}

private final class TestClock: @unchecked Sendable {
    private var value: Date
    private let lock = NSLock()

    init(_ value: Date) { self.value = value }

    func read() -> Date { lock.withLock { value } }

    func advance(_ seconds: TimeInterval) { lock.withLock { value.addTimeInterval(seconds) } }
}

@Test func codexWindowsAndCredit() throws {
    let usage = try CodexReader.parse(fixture("codex-ratelimits.json"), now: now)
    #expect(usage.tier == "Pro Lite")
    #expect(usage.windows == [UsageWindow(id: "weekly", label: "Weekly", used: 0.58,
                                          resetsAt: Date(timeIntervalSince1970: 1796098505), length: 604800)])
    #expect(usage.resetCredits == [ResetCredit(id: "RateLimitResetCredit_fixture", title: "Full reset",
                                               expiresAt: Date(timeIntervalSince1970: 1798264426))])
}

@Test func durationLabels() throws {
    let cases: [(Int, String, String)] = [
        (300, "five-hour", "5-hour"), (10080, "weekly", "Weekly"), (43200, "monthly", "Monthly"),
        (180, "3-hour", "3-hour"), (2880, "2-day", "2-day"),
    ]
    for (minutes, id, label) in cases {
        let data = Data(#"{"result":{"planType":"team-pro","primary":{"usedPercent":5,"windowDurationMins":\#(minutes)}}}"#.utf8)
        let usage = try CodexReader.parse(data)
        #expect(usage.tier == "Team Pro")
        #expect(usage.windows.first?.id == id)
        #expect(usage.windows.first?.label == label)
        #expect(usage.windows.first?.length == TimeInterval(minutes * 60))
    }
}

@Test(arguments: [ResetOutcome.reset, .nothingToReset, .noCredit, .alreadyRedeemed])
func codexResetOutcome(expected: ResetOutcome) async throws {
    let reader = try CodexReader(executable: fixtureURL("fake-codex.sh"))
    let outcome = try await reader.useResetCredit(id: expected == .noCredit ? nil : expected.rawValue)
    #expect(outcome == expected)
}

@Test func codexResetUsesNewIdempotencyKeyForEachCall() async throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appending(path: "meters-tests-" + UUID().uuidString)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    let executable = directory.appending(path: "fake-codex.sh")
    let log = directory.appending(path: "fake-codex.sh.keys")
    try files.copyItem(at: fixtureURL("fake-codex.sh"), to: executable)
    try Data().write(to: log)

    let reader = CodexReader(executable: executable)
    #expect(try await reader.useResetCredit(id: "reset") == .reset)
    #expect(try await reader.useResetCredit(id: "reset") == .reset)
    let keys = try String(contentsOf: log, encoding: .utf8).split(whereSeparator: \.isNewline)
    #expect(keys.count == 2)
    #expect(Set(keys).count == 2)
}

@Test func codexReadsThroughAppServer() async throws {
    let reader = try CodexReader(executable: fixtureURL("fake-codex.sh"))
    let usage = try await reader.read()
    #expect(usage.tier == "Pro")
    #expect(usage.windows.first?.used == 0.02)
}

@Test(arguments: ["agy-usage.json", "agy-usage.txt"])
func antigravityWindows(name: String) throws {
    let usage = try AntigravityReader.parse(fixture(name), now: now)
    let fullPrecision = name.hasSuffix(".json")
    #expect(usage.tier == nil)
    #expect(usage.windows.map(\.id) == ["gemini-five-hour", "gemini-weekly", "claude-and-gpt-five-hour", "claude-and-gpt-weekly"])
    #expect(usage.windows.map(\.pool) == ["Gemini", "Gemini", "Claude and GPT", "Claude and GPT"])
    #expect(usage.windows.map(\.length) == [18000, 604800, 18000, 604800])
    #expect(usage.windows.map(\.used) == (fullPrecision ? [1 - 0.7410619258880615, 1 - 0.9025373458862305, 0, 0]
                                                       : [1 - 0.74, 1 - 0.90, 0, 0]))
    let resets: [Date?] = [try date("2026-11-30T02:45:57Z"), try date("2026-12-03T13:16:38Z"), nil, nil]
    #expect(usage.windows.map(\.resetsAt) == resets)
}

@Test func antigravityExcludesDisabledBucket() throws {
    var body = try jsonObject(fixture("agy-usage.json"))
    var command = try #require(body["command"] as? [String: Any])
    var data = try #require(command["data"] as? [String: Any])
    var groups = try #require(data["groups"] as? [[String: Any]])
    var buckets = try #require(groups[0]["buckets"] as? [[String: Any]])
    buckets[0]["disabled"] = true
    groups[0]["buckets"] = buckets
    data["groups"] = groups
    command["data"] = data
    body["command"] = command
    let usage = try AntigravityReader.parse(JSONSerialization.data(withJSONObject: body), now: now)
    #expect(usage.windows.map(\.id) == ["gemini-five-hour", "claude-and-gpt-five-hour", "claude-and-gpt-weekly"])
}

@Test(arguments: ["missing", "wrong name", "no groups", "empty groups"])
func antigravityUsesEnvelopeTextBeforeRerunning(shape: String) async throws {
    var body = try jsonObject(fixture("agy-usage.json"))
    switch shape {
    case "missing": body["command"] = nil
    case "wrong name": body["command"] = ["name": "other"]
    case "no groups": body["command"] = ["name": "usage", "data": [:]]
    default: body["command"] = ["name": "usage", "data": ["groups": []]]
    }
    let envelope = try JSONSerialization.data(withJSONObject: body)
    let reader = AntigravityReader(executable: URL(fileURLWithPath: "/fixture/agy"), run: { _, args, _, _, _ in
        #expect(args.contains("--output-format"))
        return ProcessResult(output: envelope, status: 0)
    }, now: { now })
    let expected = try AntigravityReader.parse(fixture("agy-usage.txt"), now: now)
    #expect(try await reader.read().windows == expected.windows)
}

@Test func antigravityRerunsIfEnvelopeTextCannotBeParsed() async throws {
    let text = try fixture("agy-usage.txt")
    let reader = AntigravityReader(executable: URL(fileURLWithPath: "/fixture/agy"), run: { _, args, _, _, _ in
        if args.contains("--output-format") {
            return ProcessResult(output: Data(#"{"status":"SUCCESS","response":"unusable"}"#.utf8), status: 0)
        }
        #expect(args == ["-p", "/usage"])
        return ProcessResult(output: text, status: 0)
    }, now: { now })
    #expect(try await reader.read().windows == AntigravityReader.parse(text, now: now).windows)
}

@Test func zaiQuota() throws {
    let usage = try ZaiReader.parse(fixture("zai-quota.json"), now: now)
    #expect(usage.tier == "Lite")
    #expect(usage.windows == [
        UsageWindow(id: "five-hour", label: "5-hour", used: 0, resetsAt: nil, length: 18000),
        UsageWindow(id: "weekly", label: "Weekly", used: 0.1498,
                    resetsAt: Date(timeIntervalSince1970: 1796018528.984), length: 604800),
    ])
}

@Test func zaiReaderUsesQuotaKeychainItemAndChecksHTTPStatusFirst() async throws {
    actor Keychain {
        var services: [String] = []

        func read(_ service: String, _ account: String?) -> String {
            services.append(service)
            #expect(account == nil)
            return "fixture"
        }
    }
    let keychain = Keychain()
    let server = ClaudeStub([HTTPResponse(status: 503, body: Data("not JSON".utf8)),
                            HTTPResponse(status: 200, body: Data(#"{"code":403,"success":false,"msg":"untrusted"}"#.utf8)),
                            HTTPResponse(status: 200, body: try fixture("zai-quota.json"))])
    let reader = ZaiReader(keychain: { await keychain.read($0, $1) },
                           fetch: { try await server.fetch($0, $1) }, now: { now })
    await #expect(throws: PlanError.failed("Z.ai quota: HTTP 503")) { try await reader.read() }
    await #expect(throws: PlanError.failed("Z.ai quota: code 403")) { try await reader.read() }
    #expect(try await reader.read().tier == "Lite")
    #expect(await keychain.services == Array(repeating: "zai-api-key", count: 3))
}
