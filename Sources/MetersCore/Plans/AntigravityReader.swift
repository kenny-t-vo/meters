import Foundation

public struct AntigravityReader: PlanReader {
    public let id = "antigravity"
    public let name = "Antigravity"

    private let executable: URL?
    private let run: RunProcess
    private let now: @Sendable () -> Date

    public init() { self.init(executable: nil, run: Subprocess.run) }

    init(executable: URL?, run: @escaping RunProcess, now: @escaping @Sendable () -> Date = Date.init) {
        self.executable = executable
        self.run = run
        self.now = now
    }

    public func read() async throws -> PlanUsage {
        let executable = try executable ?? Services.executable("agy")
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: "meters-agy-" + UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }

        // codexbar (mit): browser launch commands on the probe's path are no-ops
        let bin = directory.appending(path: "bin")
        try files.createDirectory(at: bin, withIntermediateDirectories: false)
        for name in ["open", "xdg-open"] {
            let stub = bin.appending(path: name)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: stub)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = bin.path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        let output = try await run(executable, ["-p", "/usage", "--output-format", "json", "--print-timeout", "90s"],
                                   directory, environment, 100)
        if let usage = try? Self.parse(output.output, now: now(), allowText: output.status == 0) {
            return usage
        }
        let fallback = try await run(executable, ["-p", "/usage"], directory, environment, 100)
        guard fallback.status == 0 else { throw PlanError.failed("Antigravity usage failed") }
        return try Self.parseText(fallback.output, now: now())
    }

    static func parse(_ data: Data, now: Date = Date(), allowText: Bool = true) throws -> PlanUsage {
        if let body = try? jsonObject(data) {
            if let usage = try? parseJSON(body, now: now) { return usage }
            if let response = body["response"] as? String { return try parseText(Data(response.utf8), now: now) }
            throw PlanError.failed("Invalid Antigravity usage response")
        }
        guard allowText else { throw PlanError.failed("Antigravity usage failed") }
        return try parseText(data, now: now)
    }

    private static func parseJSON(_ body: [String: Any], now: Date) throws -> PlanUsage {
        guard body["status"] as? String == "SUCCESS",
              let command = body["command"] as? [String: Any], command["name"] as? String == "usage",
              let data = command["data"] as? [String: Any], let groups = data["groups"] as? [Any], !groups.isEmpty else {
            throw PlanError.failed("Invalid Antigravity usage response")
        }
        let windows: [UsageWindow] = groups.flatMap { value -> [UsageWindow] in
            guard let group = value as? [String: Any], let name = group["name"] as? String,
                  let buckets = group["buckets"] as? [Any] else { return [] }
            return buckets.compactMap { item -> UsageWindow? in
                guard let bucket = item as? [String: Any], jsonBool(bucket["disabled"]) != true,
                      let remaining = bucket["remaining_fraction"] as? Double else { return nil }
                let window = bucket["window"] as? String ?? ""
                let minutes: Int?
                if window.isEmpty {
                    minutes = duration(in: bucket["id"] as? String ?? "")
                        ?? duration(in: bucket["name"] as? String ?? "")
                } else {
                    switch window.lowercased() {
                    case "5h", "session", "five-hour": minutes = 300
                    case "weekly": minutes = 10080
                    default: minutes = nil
                    }
                }
                return minutes.map { makeWindow(pool: name, minutes: $0, remaining: remaining, reset: bucket["reset_time"]) }
            }
        }
        return usage(windows, now: now)
    }

    private static func parseText(_ data: Data, now: Date) throws -> PlanUsage {
        let windows = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line -> UsageWindow? in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 4, let minutes = duration(in: String(fields[1])),
                  fields[2].hasSuffix("%"), let percent = Double(fields[2].dropLast()), percent.isFinite else { return nil }
            return makeWindow(pool: String(fields[0]), minutes: minutes, remaining: percent / 100, reset: String(fields[3]))
        }
        guard !windows.isEmpty else { throw PlanError.failed("Antigravity usage unavailable") }
        return usage(windows, now: now)
    }

    private static func duration(in name: String) -> Int? {
        let lower = name.lowercased()
        if lower.contains("weekly") { return 10080 }
        if ["5h", "5-hour", "session", "five-hour", "five hour"].contains(where: lower.contains) { return 300 }
        return nil
    }

    private static func makeWindow(pool raw: String, minutes: Int, remaining: Double, reset: Any?) -> UsageWindow {
        let lower = raw.lowercased()
        let pool: String
        if lower.contains("gemini") {
            pool = raw.contains(where: \.isNumber) ? raw : "Gemini"
        } else if lower.contains("claude") || lower.contains("gpt") {
            pool = "Claude and GPT"
        } else {
            pool = lower.hasSuffix(" models") ? String(raw.dropLast(" models".count)) : raw
        }
        let slug = pool.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: "-")
        let date = sourceDate(reset)
        var window = WindowDuration(minutes: minutes).window(
            used: 1 - remaining, resetsAt: date?.timeIntervalSince1970 == 0 ? nil : date
        )
        window.id = slug + "-" + window.id
        window.pool = pool
        return window
    }

    private static func usage(_ windows: [UsageWindow], now: Date) -> PlanUsage {
        var pools: [String] = []
        let byPool = Dictionary(grouping: windows) { window in
            let pool = window.pool ?? ""
            if !pools.contains(pool) { pools.append(pool) }
            return pool
        }
        let ordered = pools.filter { $0.lowercased().contains("gemini") }
            + pools.filter { !$0.lowercased().contains("gemini") }
        return PlanUsage(id: "antigravity", name: "Antigravity", tier: nil, windows: ordered.flatMap { pool in
            (byPool[pool] ?? []).sorted { ($0.length ?? 0) < ($1.length ?? 0) }
        }, fetchedAt: now)
    }
}
