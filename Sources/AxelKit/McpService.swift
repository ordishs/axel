import AxelCore
import AxelData
import AxelMCP
import Foundation

public enum McpStatus: Equatable, Sendable {
    case off
    case running(port: Int)
    case failed(String)
}

final class SourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var sources: Set<Source> = []

    var value: Set<Source> {
        get { lock.withLock { sources } }
        set { lock.withLock { sources = newValue } }
    }
}

public final class McpService: @unchecked Sendable {
    public let clients: McpClientStore
    public let log: McpLog

    private let handler: McpHandler
    private let sources = SourceBox()
    private let lock = NSLock()
    private var server: McpServer?

    public init(paths: AxelPaths, data: DataReading, clock: Clock) {
        clients = McpClientStore(url: paths.mcpClientsFile)
        log = McpLog(url: paths.mcpLogFile)

        let sources = sources
        let toolbox = McpToolbox(data: data, enabled: { sources.value }, clock: clock)

        handler = McpHandler(toolbox: toolbox, log: log, clock: clock)
    }

    public func setSources(_ enabled: Set<Source>) {
        sources.value = enabled.subtracting([.contacts])
    }

    public func stop() {
        let running = lock.withLock { () -> McpServer? in
            let found = server

            server = nil

            return found
        }

        running?.stop()
    }

    public func apply(enabled: Bool, port: Int) async -> McpStatus {
        stop()

        guard enabled else { return .off }

        guard (0...65535).contains(port) else {
            return .failed("The port must be from 1024 to 65535.")
        }

        let next = McpServer(handler: handler, clients: clients, port: UInt16(port))

        do {
            let bound = try await next.start()

            lock.withLock { server = next }

            return .running(port: Int(bound))
        } catch {
            next.stop()

            return .failed("Axel could not open port \(port). Another app uses it. Select another port.")
        }
    }
}
