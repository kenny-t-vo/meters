import Darwin
import Foundation
import Testing
@testable import MetersCore

@Test(arguments: ["claude", "codex"])
func hookWritesAndRemovesMarker(plan: String) throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let input = Data("""
        {"session_id":"fixture-session","cwd":"/tmp/project","transcript_path":"/tmp/transcript",
         "hook_event_name":"UserPromptSubmit"}
        """.utf8)
    let markerURL = directory.appending(path: "running/\(plan)-fixture-session.json")
    let before = Date().timeIntervalSince1970
    let start = try runHook(["hook", plan, "start"], directory: directory, input: input)
    #expect(start.status == 0)
    #expect(start.output.isEmpty)
    #expect(start.errors.isEmpty)
    let marker = try JSONDecoder().decode(RunningMarker.self, from: Data(contentsOf: markerURL))
    #expect(marker.plan == plan)
    #expect(marker.sessionID == "fixture-session")
    #expect(marker.cwd == "/tmp/project")
    #expect(marker.transcriptPath == "/tmp/transcript")
    #expect(marker.hostSessionID == "local_fixture")
    #expect(marker.started >= before && marker.started <= Date().timeIntervalSince1970)
    #expect(marker.pid > 0)
    #expect(marker.processStart == ProcessStart(try #require(DarwinProcesses.info(marker.pid))))

    let stop = try runHook(["hook", plan, "stop"], directory: directory, input: input)
    #expect(stop.status == 0)
    #expect(stop.output.isEmpty)
    #expect(stop.errors.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: markerURL.path))

    let invalid = try runHook(["hook", plan, "start"], directory: directory, input: Data("{}".utf8))
    #expect(invalid.status == 0)
    #expect(invalid.output.isEmpty)
    #expect(invalid.errors.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: markerURL.deletingLastPathComponent().path).isEmpty)
}

@Test func hookChecksArgumentsBeforeReadingAndTimesOutOnOpenInput() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    for arguments in [["hook"], ["hook", "unknown", "start"], ["hook", "codex", "unknown"]] {
        let invalid = try runHook(arguments, directory: directory)
        #expect(invalid.status == 0)
        #expect(invalid.output.isEmpty && invalid.errors.isEmpty)
    }
    let blocked = try runHook(["hook", "codex", "start"], directory: directory)
    #expect(blocked.status == SIGALRM)
    #expect(blocked.output.isEmpty && blocked.errors.isEmpty)
}

@Test func hookBoundsInputAndLockWait() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let payload = Data(#"{"session_id":"bounded"}"#.utf8)
    let input = directory.appending(path: "stdin")
    try (payload + Data(repeating: 32, count: 8 * 1024 * 1024 - payload.count) + Data("invalid".utf8)).write(to: input)
    let start = ["hook", "codex", "start"]
    let markerDirectory = directory.appending(path: "running")
    let marker = markerDirectory.appending(path: "codex-bounded.json")
    #expect(try runHook(start, directory: directory, inputFile: input).status == 0)
    #expect(FileManager.default.fileExists(atPath: marker.path))
    try FileManager.default.removeItem(at: marker)

    let fd = open(markerDirectory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    try #require(fd >= 0)
    defer { close(fd) }
    try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
    let blocked = try runHook(start, directory: directory, input: payload)
    #expect(blocked.status == 0)
    #expect(blocked.output.isEmpty && blocked.errors.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
}

@Test func scanMarkers() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let desktop = directory.appending(path: "desktop")
    let markerDirectory = directory.appending(path: "running")
    try FileManager.default.createDirectory(at: markerDirectory, withIntermediateDirectories: false)
    let now = Date(timeIntervalSince1970: 1795989600)
    let start = now.timeIntervalSince1970 - 900
    let transcript = directory.appending(path: "transcript.jsonl")
    let interrupted = #"{"type":"user","message":{"content":"[Request interrupted by user]"}}"#
    let last = #"{"type":"assistant","message":{"content":"done"}}"#
    try Data((String(repeating: "x", count: 65536) + "\n" + interrupted + "\n" + last + "\n").utf8).write(to: transcript)

    let desktopFile = desktop.appending(path: "account/project/local_fixture.json")
    try FileManager.default.createDirectory(at: desktopFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(#"{"title":"Agent plans menu bar widget"}"#.utf8).write(to: desktopFile)
    let markers = [
        RunningMarker(plan: "claude", sessionID: "interrupted", cwd: "/project", transcriptPath: transcript.path,
                      started: start, pid: 1, hostSessionID: nil),
        RunningMarker(plan: "claude", sessionID: "desktop", cwd: "/project", transcriptPath: nil,
                      started: start, pid: 1, hostSessionID: "local_fixture"),
        RunningMarker(plan: "codex", sessionID: "terminal", cwd: FileManager.default.homeDirectoryForCurrentUser.path,
                      transcriptPath: nil, started: start - 60, pid: 1, hostSessionID: nil),
        RunningMarker(plan: "claude", sessionID: "dead", cwd: "/project", transcriptPath: nil,
                      started: start, pid: Int32.max, hostSessionID: nil),
        RunningMarker(plan: "zai", sessionID: "stale", cwd: "/project", transcriptPath: nil,
                      started: start - 86400, pid: 1, hostSessionID: nil),
    ]
    for marker in markers {
        let file = markerDirectory.appending(path: "\(marker.plan)-\(marker.sessionID).json")
        try JSONEncoder().encode(marker).write(to: file)
    }

    func sessions() -> [RunningTask] {
        Running.scan(now: now, markerDirectory: markerDirectory, desktopDirectory: desktop).filter { $0.kind == .session }
    }

    let tasks = sessions()
    #expect(tasks.map(\.id) == ["codex:terminal", "claude:desktop"])
    let terminal = try #require(tasks.first)
    #expect(terminal.title == "~")
    #expect(terminal.openURL == nil)
    let app = try #require(tasks.last)
    #expect(app.title == "Agent plans menu bar widget")
    #expect(app.folder == "/project")
    #expect(app.startedAt == Date(timeIntervalSince1970: start))
    #expect(app.openURL?.absoluteString == "claude://claude.ai/epitaxy/local_fixture")
    if getuid() != 0 {
        try FileManager.default.setAttributes([.posixPermissions: 0o100], ofItemAtPath: desktop.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desktop.path) }
        #expect(sessions().first { $0.id == "claude:desktop" }?.title == "Agent plans menu bar widget")
    }
    #expect(!FileManager.default.fileExists(atPath: markerDirectory.appending(path: "claude-dead.json").path))
    #expect(!FileManager.default.fileExists(atPath: markerDirectory.appending(path: "zai-stale.json").path))
    #expect(FileManager.default.fileExists(atPath: markerDirectory.appending(path: "claude-interrupted.json").path))

    let quoted = #"{"type":"user","message":{"content":"Explain [Request interrupted by user]"}}"#
    try Data((interrupted + "\n" + quoted + "\n").utf8).write(to: transcript)
    #expect(sessions().contains { $0.id == "claude:interrupted" })

    let nonText = #"{"type":"user","message":{"content":[{"type":"tool_result","text":"[Request interrupted by user]"}]}}"#
    try Data(nonText.utf8).write(to: transcript)
    #expect(sessions().contains { $0.id == "claude:interrupted" })

    let textBlock = #"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#
    try Data(textBlock.utf8).write(to: transcript)
    #expect(!sessions().contains { $0.id == "claude:interrupted" })

    try Data(#"{"title":"Renamed"}"#.utf8).write(to: desktopFile)
    try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: desktopFile.path)
    #expect(sessions().first { $0.id == "claude:desktop" }?.title == "Renamed")

    let moved = desktop.appending(path: "other/project/local_fixture.json")
    try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.removeItem(at: desktopFile)
    try Data(#"{"title":"Moved"}"#.utf8).write(to: moved)
    #expect(sessions().first { $0.id == "claude:desktop" }?.title == "Moved")
}

@Test func scanChecksProcessIdentityAndCodexActivity() throws {
    let directory = try makeTestDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let now = Date(timeIntervalSince1970: 1795989600)
    let pid = getpid()
    let actual = ProcessStart(try #require(DarwinProcesses.info(pid)))
    let transcript = directory.appending(path: "rollout.jsonl")
    try Data().write(to: transcript)
    try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-900)], ofItemAtPath: transcript.path)
    var wrong = actual
    wrong.microseconds += 1
    let markers = [
        RunningMarker(plan: "claude", sessionID: "reused", started: now.timeIntervalSince1970, pid: pid, processStart: wrong),
        RunningMarker(plan: "claude", sessionID: "legacy", started: now.timeIntervalSince1970, pid: pid),
        RunningMarker(plan: "codex", sessionID: "inactive", transcriptPath: transcript.path,
                      started: now.timeIntervalSince1970, pid: pid, processStart: actual),
    ]
    for marker in markers {
        try JSONEncoder().encode(marker).write(to: directory.appending(path: "\(marker.plan)-\(marker.sessionID).json"))
    }
    func sessions() -> [String] {
        Running.scan(now: now, markerDirectory: directory, desktopDirectory: directory).filter { $0.kind == .session }.map(\.id)
    }
    #expect(sessions() == ["claude:legacy"])
    #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "claude-reused.json").path))
    #expect(FileManager.default.fileExists(atPath: directory.appending(path: "codex-inactive.json").path))
    try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-899)], ofItemAtPath: transcript.path)
    #expect(sessions() == ["claude:legacy", "codex:inactive"])
}

@Test func workerUsesExecutableAndScriptPosition() {
    let script = "/fixture/codex-worker"
    #expect(Running.workerKind(executableName: "python3.13", argv: ["python", script, "task"])?.plan == "codex")
    #expect(Running.workerKind(executableName: "python3", argv: ["python", "/fixture/agy-worker"])?.plan == "antigravity")
    // python.org and Command Line Tools builds both run as …/Python.app/Contents/MacOS/Python
    #expect(Running.workerKind(executableName: "Python", argv: ["/usr/bin/python3", script, "--brief", "b.md"])?.plan == "codex")
    #expect(Running.workerKind(executableName: "python", argv: ["python", "/fixture/glm-worker"])?.plan == "zai")
    #expect(Running.workerKind(executableName: "python3", argv: ["python", script, "--usage"]) == nil)
    #expect(Running.workerKind(executableName: "python3", argv: ["python", script, "--spend"]) == nil)
    #expect(Running.workerKind(executableName: "vim", argv: ["vim", script]) == nil)
    #expect(Running.workerKind(executableName: "python3", argv: ["python", "/fixture/other", script]) == nil)
}

@Test func procArgs2StopsBeforeEnvironment() {
    var argc: Int32 = 4
    var data = withUnsafeBytes(of: &argc) { Data($0) }
    data.append(Data("/usr/bin/python3\0\0\0python3\0/fixture/codex-worker\0\0task\0FIXTURE_VAR=fixture\0".utf8))
    #expect(DarwinProcesses.parseArguments(data) == ["python3", "/fixture/codex-worker", "", "task"])
    #expect(DarwinProcesses.parseArguments(data.prefix(data.count - "FIXTURE_VAR=fixture\0task\0".utf8.count)) == nil)
}

private func runHook(
    _ arguments: [String], directory: URL, input: Data? = nil, inputFile: URL? = nil
) throws -> (status: Int32, output: Data, errors: Data) {
    let binary = Bundle.module.bundleURL.deletingLastPathComponent().appending(path: "meters")
    let process = Process()
    process.executableURL = binary
    process.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    environment["METERS_STATE_DIR"] = directory.path
    environment["CLAUDE_CODE_HOST_SESSION_ID"] = "local_fixture"
    process.environment = environment
    let stdin = Pipe()
    let stdout = Pipe()
    let stderr = Pipe()
    let file = try inputFile.map { try FileHandle(forReadingFrom: $0) }
    defer { try? file?.close() }
    if let file { process.standardInput = file } else { process.standardInput = stdin }
    process.standardOutput = stdout
    process.standardError = stderr
    try process.run()
    if let input {
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while process.isRunning, ContinuousClock.now < deadline { usleep(10_000) }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    process.waitUntilExit()
    return (process.terminationStatus, stdout.fileHandleForReading.readDataToEndOfFile(), stderr.fileHandleForReading.readDataToEndOfFile())
}

private func makeTestDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appending(path: "meters-tests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}
