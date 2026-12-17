import Foundation
import Network

/// Loopback-only control and an explicit allowlist of local media files.
final class LocalServer {
    private let queue = DispatchQueue(label: "LoopDesk.Loopback", qos: .utility)
    private let lock = NSLock()
    private var control = Data("{}".utf8)
    private var assets: [String: URL] = [:]
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    var failure: ((Error) -> Void)?
    func update(control: [String: Any], assets: [String: URL]) {
        guard let data = try? JSONSerialization.data(withJSONObject: control) else { return }
        lock.lock()
        self.control = data
        self.assets = assets
        lock.unlock()
    }
    func start() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: LoopDesk.port)!)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state { DispatchQueue.main.async { self?.failure?(error) } }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            let key = ObjectIdentifier(connection)
            self.connections[key] = connection
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .cancelled, .failed: self?.connections.removeValue(forKey: key)
                default: break
                }
            }
            connection.start(queue: self.queue)
            self.receive(connection, bytes: Data())
        }
        listener.start(queue: queue)
    }
    private func receive(_ connection: NWConnection, bytes: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
            [weak self] data, _, done, error in
            guard let self, error == nil else {
                connection.cancel()
                return
            }
            var bytes = bytes
            if let data { bytes.append(data) }
            guard bytes.count < 32768 else {
                connection.cancel()
                return
            }
            guard let text = String(data: bytes, encoding: .utf8), text.contains("\r\n\r\n") else {
                if done { connection.cancel() } else { self.receive(connection, bytes: bytes) }
                return
            }
            let words = text.components(separatedBy: "\r\n")[0].split(separator: " ")
            guard words.count >= 2, ["GET", "HEAD"].contains(String(words[0])) else {
                self.send(connection, data: Data(), type: "text/plain", status: "405 Method Not Allowed")
                return
            }
            let path = String(words[1]).components(separatedBy: "?")[0]
            self.lock.lock()
            let control = self.control
            let file = self.assets[path]
            self.lock.unlock()
            let head = words[0] == "HEAD"
            if path == "/control" {
                self.send(connection, data: control, type: "application/json", head: head)
                return
            }
            guard let file, let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
                self.send(connection, data: Data(), type: "text/plain", status: "404 Not Found")
                return
            }
            let range = text.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("range:") }.map
            { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
            self.send(
                connection, data: data, type: file.pathExtension == "png" ? "image/png" : "video/quicktime",
                head: head, range: range)
        }
    }
    private func send(
        _ connection: NWConnection, data: Data, type: String, status: String = "200 OK", head: Bool = false,
        range: String? = nil
    ) {
        var body = data
        var status = status
        var extra = ""
        if let range, range.hasPrefix("bytes=") {
            let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            var start: Int?
            var end: Int?
            if parts.count == 2 {
                if parts[0].isEmpty, let n = Int(parts[1]), n > 0 {
                    start = max(0, data.count - n)
                    end = data.count - 1
                } else if let n = Int(parts[0]), n >= 0 {
                    start = n
                    end = parts[1].isEmpty ? data.count - 1 : Int(parts[1])
                }
            }
            if let start, let end, start < data.count, end >= start {
                let last = min(end, data.count - 1)
                body = data.subdata(in: start..<(last + 1))
                status = "206 Partial Content"
                extra = "Content-Range: bytes \(start)-\(last)/\(data.count)\r\n"
            } else {
                body = Data()
                status = "416 Range Not Satisfiable"
                extra = "Content-Range: bytes */\(data.count)\r\n"
            }
        }
        let headers =
            "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\nAccept-Ranges: bytes\r\n\(extra)\r\n"
        connection.send(
            content: Data(headers.utf8),
            completion: .contentProcessed { [weak connection] error in
                guard let connection else { return }
                if error != nil || head {
                    connection.cancel()
                    return
                }
                connection.send(
                    content: body,
                    completion: .contentProcessed { [weak connection] _ in connection?.cancel() })
            })
    }
}
