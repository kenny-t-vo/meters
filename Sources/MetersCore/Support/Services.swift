import Foundation

struct HTTPResponse: Sendable {
    var status: Int
    var body: Data
    var retryAfter: String? = nil
}

typealias Fetch = @Sendable (URL, [String: String]) async throws -> HTTPResponse
typealias KeychainRead = @Sendable (String, String?) async throws -> String?

enum Services {
    static func keychain(_ service: String, _ account: String?) async throws -> String? {
        var arguments = ["find-generic-password", "-s", service]
        if let account { arguments += ["-a", account] }
        arguments.append("-w")
        let result = try await Subprocess.run(
            URL(fileURLWithPath: "/usr/bin/security"), arguments: arguments, timeout: 5
        )
        guard result.status == 0 else { return nil }
        return String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func get(_ url: URL, _ headers: [String: String]) async throws -> HTTPResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url, timeoutInterval: 15)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw PlanError.failed("Invalid HTTP response")
        }
        return HTTPResponse(status: http.statusCode, body: data, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
    }

    static func executable(_ name: String) throws -> URL {
        let local = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin/" + name)
        if FileManager.default.isExecutableFile(atPath: local.path) { return local }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for directory in path.split(separator: ":", omittingEmptySubsequences: false) {
            let url = URL(fileURLWithPath: directory.isEmpty ? "." : String(directory), isDirectory: true).appending(path: name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        throw PlanError.failed("\(name) not found")
    }
}

func jsonObject(_ data: Data) throws -> [String: Any] {
    guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        throw PlanError.failed("Invalid JSON response")
    }
    return object
}

func jsonBool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, type(of: number) == type(of: NSNumber(value: false)) else { return nil }
    return number.boolValue
}

func sourceDate(_ value: Any?) -> Date? {
    guard let text = value as? String else { return nil }
    return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
        ?? (try? Date.ISO8601FormatStyle().parse(text))
}

func epochDate(_ value: Any?, scale: Double = 1) -> Date? {
    guard let timestamp = value as? Double, timestamp.isFinite else { return nil }
    return Date(timeIntervalSince1970: timestamp / scale)
}

func fraction(_ value: Double) -> Double {
    min(max(value, 0), 1)
}

struct WindowDuration {
    let minutes: Int

    var seconds: TimeInterval { TimeInterval(minutes) * 60 }

    var names: (id: String, label: String) {
        switch minutes {
        case 300: return ("five-hour", "5-hour")
        case 10080: return ("weekly", "Weekly")
        case 43200: return ("monthly", "Monthly")
        default:
            if minutes.isMultiple(of: 1440) {
                let name = "\(minutes / 1440)-day"
                return (name, name)
            }
            let hours = (Double(minutes) / 60).formatted(
                .number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_CA"))
            )
            let name = "\(hours)-hour"
            return (name, name)
        }
    }

    func window(used: Double, resetsAt: Date?) -> UsageWindow {
        let (id, label) = names
        return UsageWindow(id: id, label: label, used: fraction(used), resetsAt: resetsAt, length: seconds)
    }
}
