import Darwin
import Foundation

struct ProcessResult: Sendable {
    var output: Data
    var status: Int32
}

typealias RunProcess = @Sendable (URL, [String], URL, [String: String], TimeInterval) async throws -> ProcessResult

enum Subprocess {
    static let outputLimit = 1024 * 1024

    static func run(
        _ executable: URL,
        arguments: [String],
        directory: URL? = nil,
        environment: [String: String]? = nil,
        timeout: TimeInterval
    ) async throws -> ProcessResult {
        try await onQueue {
            let child = try ChildProcess(executable, arguments: arguments, directory: directory, environment: environment)
            defer { child.stop() }
            let deadline = DispatchTime.now() + timeout
            var output = Data()
            while let chunk = try child.read(until: deadline, untilExit: true) {
                output.append(chunk.prefix(outputLimit - output.count))
            }
            child.process.waitUntilExit()
            return ProcessResult(output: output, status: child.process.terminationStatus)
        }
    }

    static func onQueue<Value: Sendable>(_ body: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result(catching: body))
            }
        }
    }
}

final class ChildProcess {
    let process = Process()
    private let output = Pipe()
    private let input: Pipe?

    init(
        _ executable: URL,
        arguments: [String],
        directory: URL? = nil,
        environment: [String: String]? = nil,
        withInput: Bool = false
    ) throws {
        input = withInput ? Pipe() : nil
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = input.map { $0 as Any } ?? FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        if let input {
            guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
                throw PlanError.failed("Could not configure subprocess input")
            }
        }
        do {
            try process.run()
        } catch {
            throw PlanError.failed("Could not launch \(executable.lastPathComponent)")
        }
    }

    func write(_ data: Data) throws {
        guard let input else { throw PlanError.failed("Subprocess input unavailable") }
        do {
            try input.fileHandleForWriting.write(contentsOf: data)
        } catch {
            throw PlanError.failed("Could not write to subprocess")
        }
    }

    func read(until deadline: DispatchTime, untilExit: Bool = false) throws -> Data? {
        let fd = output.fileHandleForReading.fileDescriptor
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { throw PlanError.failed("Subprocess timed out") }
            let millis = (deadline.uptimeNanoseconds - now + 999_999) / 1_000_000
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let exited = untilExit && !process.isRunning
            let ready = poll(&descriptor, 1, exited ? 0 : Int32(min(millis, 50)))
            if ready < 0, errno == EINTR { continue }
            guard ready >= 0 else { throw PlanError.failed("Could not read subprocess output") }
            if ready == 0 {
                if exited { return nil }
                continue
            }
            var data = Data(count: 16_384)
            let count = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw PlanError.failed("Could not read subprocess output") }
            if count > 0 {
                data.removeSubrange(count..<data.count)
                return data
            }
            if !untilExit { return nil }
            while process.isRunning {
                guard DispatchTime.now() < deadline else { throw PlanError.failed("Subprocess timed out") }
                Thread.sleep(forTimeInterval: 0.01)
            }
            return nil
        }
    }

    func stop() {
        if process.isRunning {
            process.terminate()
            let deadline = DispatchTime.now() + 1
            while process.isRunning && DispatchTime.now() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        process.waitUntilExit()
    }
}
