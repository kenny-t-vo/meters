import Darwin
import Foundation

public enum Running {
    public static func scan(now: Date = Date()) -> [RunningTask] {
        scan(now: now, markerDirectory: MetersPaths.running, desktopDirectory: FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Claude/claude-code-sessions"))
    }

    static func scan(now: Date, markerDirectory: URL, desktopDirectory: URL) -> [RunningTask] {
        let processes = Dictionary(uniqueKeysWithValues: DarwinProcesses.list().compactMap { pid in
            DarwinProcesses.info(pid).map { (pid, $0) }
        })
        let workers = workerTasks(processes)
        let markers = liveMarkers(in: markerDirectory, now: now).filter { marker in
            !hasWorkerAncestor(marker.pid, processes: processes, workers: workers) && !interrupted(marker)
                && !inactiveCodex(marker, now: now)
        }
        let records = desktopRecords(in: desktopDirectory, for: Set(markers.compactMap(\.hostSessionID)))
        let sessions = markers.map { marker in
            let host = marker.hostSessionID.flatMap { isPathComponent($0) ? $0 : nil }
            let title = host.flatMap { records[$0] }.flatMap(DesktopTitles.shared.title)
            var link: URL?
            if let host {
                var components = URLComponents()
                components.scheme = "claude"
                components.host = "claude.ai"
                components.path = "/epitaxy/" + host
                link = components.url
            }
            return RunningTask(id: marker.plan + ":" + marker.sessionID, plan: marker.plan, kind: .session,
                               title: title ?? folderName(marker.cwd) ?? marker.sessionID, folder: marker.cwd,
                               startedAt: Date(timeIntervalSince1970: marker.started), openURL: link)
        }
        return (Array(workers.values) + sessions).sorted {
            if $0.startedAt == $1.startedAt { return $0.id < $1.id }
            return $0.startedAt < $1.startedAt
        }
    }

    private static func liveMarkers(in directory: URL, now: Date) -> [RunningMarker] {
        let files = children(of: directory)
        return files.compactMap { file in
            guard file.pathExtension == "json", let data = try? Data(contentsOf: file),
                  let marker = try? JSONDecoder().decode(RunningMarker.self, from: data), marker.pid > 0 else { return nil }
            let dead = kill(marker.pid, 0) == -1 && errno == ESRCH
            let reused = marker.processStart.map { recorded in
                DarwinProcesses.info(marker.pid).map(ProcessStart.init).map { $0 != recorded } ?? false
            } ?? false
            if dead || reused || now.timeIntervalSince1970 - marker.started > 86400 {
                withMarkerLock(directory) {
                    if (try? Data(contentsOf: file)) == data { try? FileManager.default.removeItem(at: file) }
                }
                return nil
            }
            return marker
        }
    }

    private static func inactiveCodex(_ marker: RunningMarker, now: Date) -> Bool {
        guard marker.plan == "codex", let path = marker.transcriptPath,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date else { return false }
        return now.timeIntervalSince(modified) >= 15 * 60
    }

    private static func interrupted(_ marker: RunningMarker) -> Bool {
        guard marker.plan == "claude" || marker.plan == "zai", let path = marker.transcriptPath,
              let file = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return false }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd() else { return false }
        let size: UInt64 = 64 * 1024
        let start = end > size ? end - size : 0
        guard (try? file.seek(toOffset: start)) != nil, let tail = try? file.read(upToCount: Int(size)) else { return false }
        for line in tail.split(separator: 10).reversed() {
            guard let entry = try? jsonObject(line), entry["type"] as? String == "user" else { continue }
            if let date = sourceDate(entry["timestamp"]), date.timeIntervalSince1970 < marker.started { return false }
            let content = (entry["message"] as? [String: Any])?["content"]
            let prefix = "[Request interrupted by user"
            if let text = content as? String { return text.hasPrefix(prefix) }
            return (content as? [Any] ?? []).contains { item in
                guard let block = item as? [String: Any], block["type"] as? String == "text",
                      let text = block["text"] as? String else { return false }
                return text.hasPrefix(prefix)
            }
        }
        return false
    }

    static func workerKind(executableName: String, argv: [String]) -> (name: String, plan: String, child: String)? {
        // framework builds run as …/Python.app/Contents/MacOS/Python
        guard executableName.lowercased().hasPrefix("python"), argv.count > 1,
              !argv.contains("--usage"), !argv.contains("--spend") else { return nil }
        let script = argv[1]
        if script.hasSuffix("/codex-worker") { return ("codex-worker", "codex", "codex") }
        if script.hasSuffix("/agy-worker") { return ("agy-worker", "antigravity", "agy") }
        if script.hasSuffix("/glm-worker") { return ("glm-worker", "zai", "claude") }
        return nil
    }

    private static func workerTasks(_ processes: [pid_t: proc_bsdinfo]) -> [pid_t: RunningTask] {
        let children = Dictionary(grouping: processes) { pid_t(bitPattern: $0.value.pbi_ppid) }
        var workers: [pid_t: RunningTask] = [:]
        for (pid, info) in processes {
            guard let name = DarwinProcesses.executableName(pid), name.lowercased().hasPrefix("python"),
                  let argv = DarwinProcesses.arguments(pid), let worker = workerKind(executableName: name, argv: argv)
            else { continue }

            let child = children[pid]?.map(\.key).sorted().first { child in
                DarwinProcesses.executableName(child) == worker.child
            }
            let folder = child.flatMap(DarwinProcesses.directory) ?? DarwinProcesses.directory(pid)
            let title = folderName(folder).map { worker.name + " · " + $0 } ?? worker.name
            let start = TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
            workers[pid] = RunningTask(id: "worker:\(pid)", plan: worker.plan, kind: .worker, title: title, folder: folder,
                                       startedAt: Date(timeIntervalSince1970: start), openURL: nil)
        }
        return workers
    }

    private static func hasWorkerAncestor(
        _ pid: pid_t, processes: [pid_t: proc_bsdinfo], workers: [pid_t: RunningTask]
    ) -> Bool {
        var seen: Set<pid_t> = []
        var current = pid
        while current > 1, seen.insert(current).inserted {
            if workers[current] != nil { return true }
            guard let info = processes[current] else { return false }
            current = pid_t(bitPattern: info.pbi_ppid)
        }
        return false
    }

    private static func folderName(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: path).standardizedFileURL
        if folder.path == FileManager.default.homeDirectoryForCurrentUser.path { return "~" }
        return folder.lastPathComponent
    }

    fileprivate static func children(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles])) ?? []
    }

    private static func desktopRecords(in directory: URL, for ids: Set<String>) -> [String: URL] {
        let names = ids.filter(isPathComponent)
        guard !names.isEmpty else { return [:] }
        return DesktopRecords.shared.lookup(in: directory, for: names)
    }
}

private final class DesktopRecords: @unchecked Sendable {
    static let shared = DesktopRecords()
    private let lock = NSLock()
    private var cache: [URL: [String: URL]] = [:]

    func lookup(in directory: URL, for ids: Set<String>) -> [String: URL] {
        lock.withLock {
            let files = FileManager.default
            var entries = cache[directory, default: [:]]
            var missing = ids
            var records: [String: URL] = [:]
            for id in ids {
                if let file = entries[id], files.fileExists(atPath: file.path) {
                    records[id] = file
                    missing.remove(id)
                } else {
                    entries[id] = nil
                }
            }
            if !missing.isEmpty {
                search: for account in Running.children(of: directory) {
                    for project in Running.children(of: account) {
                        for id in missing {
                            let file = project.appending(path: id + ".json")
                            guard files.fileExists(atPath: file.path) else { continue }
                            records[id] = file
                            entries[id] = file
                            missing.remove(id)
                        }
                        if missing.isEmpty { break search }
                    }
                }
            }
            cache[directory] = entries
            return records
        }
    }
}

private final class DesktopTitles: @unchecked Sendable {
    private struct Entry: Sendable {
        var modified: Date
        var title: String?
    }

    static let shared = DesktopTitles()
    private let lock = NSLock()
    private var cache: [URL: Entry] = [:]

    func title(_ url: URL) -> String? {
        let maximum = 8 * 1024 * 1024
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? Int, size <= maximum else { return nil }
        if let entry = lock.withLock({ cache[url] }), entry.modified == modified { return entry.title }

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximum + 1), data.count <= maximum else { return nil }
        let title = (try? jsonObject(data))?["title"] as? String
        lock.withLock { cache[url] = Entry(modified: modified, title: title) }
        return title
    }
}
