import Foundation
import Network

public final class LocalHTTPServer: @unchecked Sendable {
    public struct Request: Sendable {
        public var method: String
        public var path: String
        public var headers: [String: String]
        public var body: Data

        public func header(_ name: String) -> String? {
            headers[name.lowercased()]
        }
    }

    public struct Response: Sendable {
        public var status: Int
        public var headers: [String: String]
        public var body: Data
        public var delay: TimeInterval?
        public var truncateAfterBytes: Int?

        public init(status: Int = 200, headers: [String: String] = [:], body: Data = Data(), delay: TimeInterval? = nil, truncateAfterBytes: Int? = nil) {
            self.status = status
            self.headers = headers
            self.body = body
            self.delay = delay
            self.truncateAfterBytes = truncateAfterBytes
        }

        public static func json(_ text: String, status: Int = 200, delay: TimeInterval? = nil) -> Response {
            Response(status: status, headers: ["Content-Type": "application/json"], body: Data(text.utf8), delay: delay)
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "axel.tests.http")
    private let handler: @Sendable (Request) -> Response
    private let lock = NSLock()
    private var seen: [Request] = []
    private var connections: [NWConnection] = []

    public let port: UInt16

    public init(handler: @escaping @Sendable (Request) -> Response) throws {
        self.handler = handler

        let parameters = NWParameters.tcp

        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true

        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)

        self.listener = listener

        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }

        var accept: ((NWConnection) -> Void)?

        listener.newConnectionHandler = { accept?($0) }
        listener.start(queue: queue)

        _ = ready.wait(timeout: .now() + 5)

        guard let port = listener.port?.rawValue else {
            throw NSError(domain: "LocalHTTPServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "The test server did not start."])
        }

        self.port = port

        accept = { [weak self] connection in
            self?.serve(connection)
        }
    }

    public var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    public var requests: [Request] {
        lock.withLock { seen }
    }

    public func stop() {
        listener.cancel()
        lock.withLock { connections }.forEach { $0.cancel() }
    }

    deinit {
        listener.cancel()
    }

    private func serve(_ connection: NWConnection) {
        lock.withLock { connections.append(connection) }
        connection.start(queue: queue)
        receive(connection, Data())
    }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, error in
            guard let self else { return }

            var buffer = buffer

            if let data {
                buffer.append(data)
            }

            if let request = Self.parse(buffer) {
                self.lock.withLock { self.seen.append(request) }
                self.respond(connection, self.handler(request))

                return
            }

            if complete || error != nil {
                connection.cancel()

                return
            }

            self.receive(connection, buffer)
        }
    }

    private static func parse(_ buffer: Data) -> Request? {
        guard let split = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }

        let head = String(decoding: buffer[buffer.startIndex..<split.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")

        guard first.count >= 2 else { return nil }

        var headers: [String: String] = [:]

        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }

            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = buffer[split.upperBound...]

        guard body.count >= length else { return nil }

        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(length)))
    }

    private func respond(_ connection: NWConnection, _ response: Response) {
        var head = "HTTP/1.1 \(response.status) Status\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n"

        for (name, value) in response.headers {
            head += "\(name): \(value)\r\n"
        }

        var payload = Data((head + "\r\n").utf8)

        payload.append(response.truncateAfterBytes.map { response.body.prefix($0) } ?? response.body)

        queue.asyncAfter(deadline: .now() + (response.delay ?? 0)) {
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}
