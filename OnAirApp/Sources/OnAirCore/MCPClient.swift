import Foundation

/// Calls one tool on a local MCP server over stdio. A new process per call keeps it simple
/// and means a crashed or updated server never leaves On Air stuck.
public struct MCPStdioClient: Sendable {
    public let command: [String]
    public let environment: [String: String]
    public let timeout: TimeInterval

    public init(command: [String], environment: [String: String] = [:], timeout: TimeInterval = 45) {
        self.command = command
        self.environment = environment
        self.timeout = timeout
    }

    /// Returns the concatenated text content of the tool's reply.
    public func callTool(_ name: String, arguments: [String: Any]) throws -> String {
        guard let executable = command.first else { throw OnAirError.notConfigured("No calendar command set") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(command.dropFirst())
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ToolPath.forServer(inherited: env["PATH"])
        environment.forEach { env[$0.key] = $0.value }
        process.environment = env
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let reader = LineReader(handle: output.fileHandleForReading)
        try process.run()
        defer {
            reader.stop()
            if process.isRunning { process.terminate() }
        }
        let deadline = Date().addingTimeInterval(timeout)

        func send(_ message: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(0x0A)
            input.fileHandleForWriting.write(data)
        }

        func waitFor(id: Int) throws -> [String: Any] {
            while true {
                let left = deadline.timeIntervalSinceNow
                guard left > 0, let line = reader.nextLine(timeout: left) else {
                    throw OnAirError.timeout("MCP server did not answer")
                }
                guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      object["id"] as? Int == id else { continue }
                if let error = object["error"] {
                    throw OnAirError.badReply("MCP error: \(String(describing: error).prefix(200))")
                }
                return object["result"] as? [String: Any] ?? [:]
            }
        }

        try send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
            "protocolVersion": "2025-06-18", "capabilities": [String: Any](),
            "clientInfo": ["name": "OnAir", "version": "1.0"]]])
        _ = try waitFor(id: 1)
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        try send(["jsonrpc": "2.0", "id": 2, "method": "tools/call",
                  "params": ["name": name, "arguments": arguments]])
        let result = try waitFor(id: 2)
        if result["isError"] as? Bool == true { throw OnAirError.badReply("calendar tool returned an error") }
        let parts = result["content"] as? [[String: Any]] ?? []
        return parts.compactMap { $0["text"] as? String }.joined()
    }
}

/// Splits a pipe into lines on a background queue.
final class LineReader: @unchecked Sendable {
    private let handle: FileHandle
    private var buffer = Data()
    private var lines: [String] = []
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)

    init(handle: FileHandle) {
        self.handle = handle
        handle.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard let self else { return }
            if chunk.isEmpty { h.readabilityHandler = nil; self.ready.signal(); return }
            self.lock.lock()
            self.buffer.append(chunk)
            var count = 0
            while let newline = self.buffer.firstIndex(of: 0x0A) {
                let lineData = self.buffer[self.buffer.startIndex..<newline]
                self.lines.append(String(decoding: lineData, as: UTF8.self))
                self.buffer.removeSubrange(self.buffer.startIndex...newline)
                count += 1
            }
            self.lock.unlock()
            for _ in 0..<count { self.ready.signal() }
        }
    }

    func nextLine(timeout: TimeInterval) -> String? {
        guard ready.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return lines.isEmpty ? nil : lines.removeFirst()
    }

    func stop() {
        handle.readabilityHandler = nil
    }
}
