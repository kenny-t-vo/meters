import Foundation

/// one rate-limit window of a plan, such as Claude's weekly limit
public struct UsageWindow: Codable, Hashable, Sendable, Identifiable {
    /// stable within its plan: "five-hour", "weekly", "weekly-fable", "gemini-weekly"
    public var id: String
    /// as the panel prints it: "5-hour", "Weekly", "Fable"
    public var label: String
    /// a pool inside the plan with its own windows (Antigravity's "Gemini", "Claude and GPT"); nil for a plan with one pool
    public var pool: String?
    /// the one model a window is limited to (Claude's "Fable" weekly limit); nil for a window over the whole plan or pool
    public var scope: String?
    /// fraction of the window used, 0...1
    public var used: Double
    /// nil when the window has not started or the source gives no time
    public var resetsAt: Date?
    /// the window's length in seconds; nil when the source does not say
    public var length: TimeInterval?

    public init(id: String, label: String, pool: String? = nil, scope: String? = nil, used: Double, resetsAt: Date?, length: TimeInterval?) {
        self.id = id
        self.label = label
        self.pool = pool
        self.scope = scope
        self.used = used
        self.resetsAt = resetsAt
        self.length = length
    }
}

/// a saved reset a plan has granted: Codex's free rate-limit reset, Claude's "Reset for free" grants
public struct ResetCredit: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// resets left in this grant
    public var count: Int
    public var expiresAt: Date?
    /// where the reset is spent when no API here spends it (Claude: claude.ai's usage settings); nil for Codex
    public var useURL: URL?

    public init(id: String, title: String, count: Int = 1, expiresAt: Date?, useURL: URL? = nil) {
        self.id = id
        self.title = title
        self.count = count
        self.expiresAt = expiresAt
        self.useURL = useURL
    }
}

public struct PlanUsage: Codable, Hashable, Sendable, Identifiable {
    /// "claude", "codex", "antigravity", "zai"
    public var id: String
    public var name: String
    /// the provider's own name for the plan: "Ultra", "Pro Lite", "Lite"
    public var tier: String?
    public var windows: [UsageWindow]
    public var resetCredits: [ResetCredit]
    public var fetchedAt: Date

    public init(id: String, name: String, tier: String?, windows: [UsageWindow], resetCredits: [ResetCredit] = [], fetchedAt: Date) {
        self.id = id
        self.name = name
        self.tier = tier
        self.windows = windows
        self.resetCredits = resetCredits
        self.fetchedAt = fetchedAt
    }
}

public enum PlanError: Error, Sendable, Equatable, LocalizedError {
    /// no credentials on this Mac
    case notSignedIn(String)
    /// Claude's access token is past expiresAt; the Claude CLI renews it when it next runs, until its sign-in itself ends
    case signInExpired
    /// the Claude CLI's sign-in has ended: the Keychain item has no claudeAiOauth or empty tokens with loginEnded
    case signInEnded
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn(let what): "Not signed in (\(what))"
        case .signInExpired: "Sign-in expired; run claude auth login if it lasts"
        case .signInEnded: "Sign-in ended; run claude auth login"
        case .failed(let why): why
        }
    }
}

public protocol PlanReader: Sendable {
    var id: String { get }
    var name: String { get }
    func read() async throws -> PlanUsage
}

/// the outcomes of Codex's account/rateLimitResetCredit/consume
public enum ResetOutcome: String, Codable, Sendable {
    case reset, nothingToReset, noCredit, alreadyRedeemed
}

/// a turn or worker run in progress
public struct RunningTask: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case session, worker }

    /// "claude:<session id>", "codex:<session id>", "worker:<pid>"
    public var id: String
    /// the PlanUsage.id it draws on
    public var plan: String
    public var kind: Kind
    /// a desktop session's title, else the folder's name, else the worker's name
    public var title: String
    public var folder: String?
    public var startedAt: Date
    /// claude://claude.ai/epitaxy/<local id> for a Claude desktop session
    public var openURL: URL?

    public init(id: String, plan: String, kind: Kind, title: String, folder: String?, startedAt: Date, openURL: URL?) {
        self.id = id
        self.plan = plan
        self.kind = kind
        self.title = title
        self.folder = folder
        self.startedAt = startedAt
        self.openURL = openURL
    }
}

public struct PlanFailure: Codable, Hashable, Sendable {
    public var plan: String
    public var name: String
    public var message: String

    public init(plan: String, name: String, message: String) {
        self.plan = plan
        self.name = name
        self.message = message
    }
}

/// what `meters --json` prints and the app can load with --demo
public struct Snapshot: Codable, Sendable {
    public var plans: [PlanUsage]
    public var failures: [PlanFailure]
    public var running: [RunningTask]
    public var takenAt: Date

    public init(plans: [PlanUsage], failures: [PlanFailure], running: [RunningTask], takenAt: Date) {
        self.plans = plans
        self.failures = failures
        self.running = running
        self.takenAt = takenAt
    }
}

public enum MetersJSON {
    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

public enum MetersPaths {
    /// ~/.cache/meters, or METERS_STATE_DIR when set (tests)
    public static var state: URL {
        if let dir = ProcessInfo.processInfo.environment["METERS_STATE_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache/meters", directoryHint: .isDirectory)
    }

    /// one JSON file per turn in progress, written by `meters hook`
    public static var running: URL { state.appending(path: "running", directoryHint: .isDirectory) }

    public static var snapshot: URL { state.appending(path: "snapshot.json") }
}
