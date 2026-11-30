import Foundation

final class JSONRPC {
    private let child: ChildProcess
    private var buffer = Data()

    init(executable: URL, arguments: [String]) throws {
        child = try ChildProcess(executable, arguments: arguments, withInput: true)
    }

    func stop() { child.stop() }

    func send(_ method: String, id: Int? = nil, params: [String: Any]? = nil) throws {
        var message: [String: Any] = ["method": method]
        message["id"] = id
        message["params"] = params
        var data = try JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes])
        data.append(10)
        try child.write(data)
    }

    func response(id: Int, timeout: TimeInterval) throws -> Data {
        let deadline = DispatchTime.now() + timeout
        while true {
            guard DispatchTime.now() < deadline else { throw PlanError.failed("Subprocess timed out") }
            while let newline = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: newline)
                buffer.removeFirst(line.count + 1)
                guard let message = try? jsonObject(line), message["id"] as? Int == id else { continue }
                guard message["error"] == nil, message["result"] != nil else {
                    throw PlanError.failed("Codex request failed")
                }
                return line
            }
            guard let data = try child.read(until: deadline) else {
                throw PlanError.failed("Codex app-server closed its output")
            }
            guard buffer.count + data.count <= Subprocess.outputLimit else {
                throw PlanError.failed("Codex app-server output exceeded 1 MiB")
            }
            buffer.append(data)
        }
    }
}
