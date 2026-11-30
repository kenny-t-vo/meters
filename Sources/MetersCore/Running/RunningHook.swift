import Darwin
import Foundation

struct RunningMarker: Codable {
    var plan: String
    var sessionID: String
    var cwd: String?
    var transcriptPath: String?
    var started: TimeInterval
    var pid: pid_t
    var processStart: ProcessStart? = nil
    var hostSessionID: String?

    enum CodingKeys: String, CodingKey {
        case plan, sessionID = "session_id", cwd, transcriptPath = "transcript_path", started, pid
        case processStart = "process_start"
        case hostSessionID = "host_session_id"
    }
}

extension Running {
    public static func hook(plan: String, action: String) {
        guard ["claude", "codex", "antigravity", "zai"].contains(plan),
              action == "start" || action == "stop" else { return }
        guard let input = hookInput(),
              let payload = try? jsonObject(input),
              let session = payload["session_id"] as? String, isPathComponent(session) else { return }

        let directory = MetersPaths.running
        let file = directory.appending(path: "\(plan)-\(session).json")
        if action == "stop" {
            withMarkerLock(directory) { try? FileManager.default.removeItem(at: file) }
            return
        }

        let pid = sessionPID()
        let marker = RunningMarker(plan: plan, sessionID: session, cwd: payload["cwd"] as? String,
                                   transcriptPath: payload["transcript_path"] as? String, started: Date().timeIntervalSince1970,
                                   pid: pid, processStart: DarwinProcesses.info(pid).map(ProcessStart.init),
                                   hostSessionID: ProcessInfo.processInfo.environment["CLAUDE_CODE_HOST_SESSION_ID"])
        guard let data = try? JSONEncoder().encode(marker),
              (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                         attributes: [.posixPermissions: 0o700])) != nil else { return }
        withMarkerLock(directory) { try? data.write(to: file, options: .atomic) }
    }

    private static func hookInput() -> Data? {
        var input = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        // the input carries the whole prompt, so the cap is well above any pasted text
        let limit = 8 * 1024 * 1024
        while input.count < limit {
            let count = read(STDIN_FILENO, &buffer, min(buffer.count, limit - input.count))
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            input.append(contentsOf: buffer.prefix(count))
        }
        return input
    }

    static func isPathComponent(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && !value.contains("/") && !value.contains("\0")
    }

    // stale-marker removal and hook writes share the directory lock
    static func withMarkerLock(_ directory: URL, _ body: () -> Void) {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let deadline = DispatchTime.now().uptimeNanoseconds + 200_000_000
        repeat {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                body()
                return
            }
            guard errno == EWOULDBLOCK || errno == EINTR else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return }
            usleep(useconds_t(min(10_000, (deadline - now) / 1_000)))
        } while DispatchTime.now().uptimeNanoseconds < deadline
    }

    private static func sessionPID() -> pid_t {
        let parent = getppid()
        let agents = Set(["claude", "codex"])
        var pid = parent
        for _ in 0..<8 {
            guard pid > 1 else { break }
            if let name = DarwinProcesses.executableName(pid), agents.contains(name) { return pid }
            if let name = DarwinProcesses.argumentZeroName(pid), agents.contains(name) { return pid }
            guard let info = DarwinProcesses.info(pid) else { break }
            pid = pid_t(bitPattern: info.pbi_ppid)
        }
        return parent
    }
}
