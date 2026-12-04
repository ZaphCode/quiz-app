import Foundation

/// Wraps a JSON value so it can cross a continuation boundary.
struct JSONBox: @unchecked Sendable {
    let value: Any
    var dict: [String: Any] { value as? [String: Any] ?? [:] }
}

struct ACPError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// A JSON-RPC 2.0 connection over newline-delimited JSON on an ACP agent's stdio
/// (the transport Zed uses). The agent gets no fs/terminal capabilities and every tool
/// permission request is rejected, so it can only answer with text.
final class ACPConnection {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private var buffer = Data()
    private var nextId = 1
    private var pending: [Int: CheckedContinuation<JSONBox, Error>] = [:]
    private(set) var stderrTail = ""
    private(set) var isRunning = false

    /// `session/update` notifications: (sessionId, update).
    var onUpdate: ((String, [String: Any]) -> Void)?
    /// Called once when the process exits or the pipe closes.
    var onExit: ((String) -> Void)?

    init(command: URL, arguments: [String], cwd: URL) throws {
        process.executableURL = command
        process.arguments = arguments
        process.currentDirectoryURL = cwd
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ingest(data) } }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let s = String(data: data, encoding: .utf8) else { return }
                    self.stderrTail = String((self.stderrTail + s).suffix(2000))
                }
            }
        }
        process.terminationHandler = { [weak self] p in
            let code = p.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.exited("agent exited (\(code))") } }
        }
        try process.run()
        isRunning = true
    }

    func terminate() {
        guard isRunning else { return }
        process.terminate()
    }

    func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        guard isRunning else { throw ACPError(message: "The agent is not running.") }
        let id = nextId
        nextId += 1
        let box = try await withCheckedThrowingContinuation { (c: CheckedContinuation<JSONBox, Error>) in
            pending[id] = c
            send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        }
        return box.dict
    }

    func notify(_ method: String, _ params: [String: Any]) {
        guard isRunning else { return }
        send(["jsonrpc": "2.0", "method": method, "params": params])
    }

    private func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(0x0A)
        do {
            try input.fileHandleForWriting.write(contentsOf: data)
        } catch {
            exited("could not write to the agent: \(error.localizedDescription)")
        }
    }

    private func ingest(_ data: Data) {
        if data.isEmpty {
            exited("agent closed its output")
            return
        }
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard !line.isEmpty,
                  let msg = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            handle(msg)
        }
    }

    private func handle(_ msg: [String: Any]) {
        let method = msg["method"] as? String
        let id = msg["id"]

        if method == nil, let id = (id as? NSNumber)?.intValue {
            guard let c = pending.removeValue(forKey: id) else { return }
            if let err = msg["error"] as? [String: Any] {
                c.resume(throwing: ACPError(message: err["message"] as? String ?? "agent error"))
            } else {
                c.resume(returning: JSONBox(value: msg["result"] ?? [String: Any]()))
            }
            return
        }

        guard let method else { return }
        let params = msg["params"] as? [String: Any] ?? [:]

        if let id {
            // A request from the agent.
            if method == "session/request_permission" {
                let options = params["options"] as? [[String: Any]] ?? []
                let reject = options.first { ["reject_once", "reject_always"].contains($0["kind"] as? String ?? "") }
                let outcome: [String: Any] = reject.flatMap { r in
                    (r["optionId"] as? String).map { ["outcome": "selected", "optionId": $0] }
                } ?? ["outcome": "cancelled"]
                send(["jsonrpc": "2.0", "id": id, "result": ["outcome": outcome]])
            } else {
                send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not supported: \(method)"]])
            }
            return
        }

        if method == "session/update", let sid = params["sessionId"] as? String, let update = params["update"] as? [String: Any] {
            onUpdate?(sid, update)
        }
    }

    private func exited(_ reason: String) {
        guard isRunning else { return }
        isRunning = false
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        let tail = stderrTail.split(separator: "\n").suffix(3).joined(separator: " ")
        let message = tail.isEmpty ? reason : "\(reason) \(tail)"
        let waiting = pending
        pending.removeAll()
        for c in waiting.values { c.resume(throwing: ACPError(message: message)) }
        if process.isRunning { process.terminate() }
        onExit?(message)
    }
}
