import Darwin
import Foundation
import SlowprintCore

@objc
public protocol SlowprintAgentXPCProtocol {
    func fetchSnapshot(
        withReply reply: @escaping (Data?, String?) -> Void
    )
    func cancelJob(
        sourceJobID: String,
        withReply reply: @escaping (String?) -> Void
    )
    func refreshQueueGeometry(
        withReply reply: @escaping (String?) -> Void
    )
    func prepareForStop(
        withReply reply: @escaping (String?) -> Void
    )
}

public struct SlowprintAgentXPCClient: AgentXPCCommunicating {
    private let machServiceName: String
    private let requestTimeout: Duration

    public init(
        machServiceName: String = slowprintAgentMachServiceName,
        requestTimeout: Duration = .seconds(2)
    ) {
        self.machServiceName = machServiceName
        self.requestTimeout = requestTimeout
    }

    public func snapshot() async throws -> SlowprintAgentSnapshot {
        let connection = makeConnection()
        let box = XPCConnectionBox(connection)
        defer { box.connection.invalidate() }

        return try await withCheckedThrowingContinuation { continuation in
            let gate = XPCCompletionGate()
            let deadline = XPCRequestDeadline(timeout: requestTimeout) {
                gate.perform {
                    box.connection.invalidate()
                    continuation.resume(
                        throwing: SlowprintAgentControlError.unavailable(
                            "request timed out"
                        )
                    )
                }
            }
            guard let proxy = box.connection.remoteObjectProxyWithErrorHandler({ error in
                gate.perform {
                    deadline.cancel()
                    continuation.resume(throwing: error)
                }
            }) as? SlowprintAgentXPCProtocol else {
                deadline.cancel()
                continuation.resume(throwing: SlowprintAgentControlError.invalidResponse)
                return
            }
            proxy.fetchSnapshot { data, errorMessage in
                gate.perform {
                    deadline.cancel()
                    if let errorMessage {
                        continuation.resume(
                            throwing: SlowprintAgentControlError.unavailable(errorMessage)
                        )
                    } else if let data {
                        do {
                            continuation.resume(
                                returning: try JSONDecoder().decode(
                                    SlowprintAgentSnapshot.self,
                                    from: data
                                )
                            )
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    } else {
                        continuation.resume(
                            throwing: SlowprintAgentControlError.invalidResponse
                        )
                    }
                }
            }
        }
    }

    public func cancel(sourceJobID: SourceJobID) async throws {
        try await requestWithoutResult { proxy, reply in
            proxy.cancelJob(sourceJobID: sourceJobID.rawValue, withReply: reply)
        }
    }

    public func refreshQueueGeometry() async throws {
        try await requestWithoutResult { proxy, reply in
            proxy.refreshQueueGeometry(withReply: reply)
        }
    }

    public func prepareForStop() async throws {
        try await requestWithoutResult { proxy, reply in
            proxy.prepareForStop(withReply: reply)
        }
    }

    private func requestWithoutResult(
        _ request: @escaping @Sendable (
            SlowprintAgentXPCProtocol,
            @escaping (String?) -> Void
        ) -> Void
    ) async throws {
        let connection = makeConnection()
        let box = XPCConnectionBox(connection)
        defer { box.connection.invalidate() }

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            let gate = XPCCompletionGate()
            let deadline = XPCRequestDeadline(timeout: requestTimeout) {
                gate.perform {
                    box.connection.invalidate()
                    continuation.resume(
                        throwing: SlowprintAgentControlError.unavailable(
                            "request timed out"
                        )
                    )
                }
            }
            guard let proxy = box.connection.remoteObjectProxyWithErrorHandler({ error in
                gate.perform {
                    deadline.cancel()
                    continuation.resume(throwing: error)
                }
            }) as? SlowprintAgentXPCProtocol else {
                deadline.cancel()
                continuation.resume(throwing: SlowprintAgentControlError.invalidResponse)
                return
            }
            request(proxy) { errorMessage in
                gate.perform {
                    deadline.cancel()
                    if let errorMessage {
                        continuation.resume(
                            throwing: SlowprintAgentControlError.unavailable(errorMessage)
                        )
                    } else {
                        continuation.resume()
                    }
                }
            }
        }
    }

    private func makeConnection() -> NSXPCConnection {
        let connection = NSXPCConnection(
            machServiceName: machServiceName,
            options: []
        )
        connection.remoteObjectInterface = NSXPCInterface(
            with: SlowprintAgentXPCProtocol.self
        )
        connection.resume()
        return connection
    }
}

public final class SlowprintAgentXPCServer:
    NSObject,
    NSXPCListenerDelegate,
    @unchecked Sendable
{
    private let listener: NSXPCListener
    private let exportedObject: SlowprintAgentXPCExportedObject

    public init(
        runtime: any SlowprintAgentRuntimeControlling,
        machServiceName: String = slowprintAgentMachServiceName
    ) {
        listener = NSXPCListener(machServiceName: machServiceName)
        exportedObject = SlowprintAgentXPCExportedObject(runtime: runtime)
        super.init()
        listener.delegate = self
    }

    public func resume() {
        listener.resume()
    }

    public func listener(
        _ listener: NSXPCListener,
        shouldAcceptNewConnection newConnection: NSXPCConnection
    ) -> Bool {
        guard newConnection.effectiveUserIdentifier == getuid() else {
            return false
        }
        newConnection.exportedInterface = NSXPCInterface(
            with: SlowprintAgentXPCProtocol.self
        )
        newConnection.exportedObject = exportedObject
        newConnection.resume()
        return true
    }
}

private final class SlowprintAgentXPCExportedObject:
    NSObject,
    SlowprintAgentXPCProtocol,
    @unchecked Sendable
{
    private let runtime: any SlowprintAgentRuntimeControlling

    init(runtime: any SlowprintAgentRuntimeControlling) {
        self.runtime = runtime
    }

    func fetchSnapshot(
        withReply reply: @escaping (Data?, String?) -> Void
    ) {
        let replyBox = XPCSnapshotReplyBox(reply)
        Task {
            do {
                let snapshot = try await runtime.snapshot()
                let data = try JSONEncoder().encode(snapshot)
                replyBox.reply(data, nil)
            } catch {
                replyBox.reply(nil, error.localizedDescription)
            }
        }
    }

    func cancelJob(
        sourceJobID: String,
        withReply reply: @escaping (String?) -> Void
    ) {
        let replyBox = XPCErrorReplyBox(reply)
        Task {
            do {
                try await runtime.cancel(
                    sourceJobID: SourceJobID(rawValue: sourceJobID)
                )
                replyBox.reply(nil)
            } catch {
                replyBox.reply(error.localizedDescription)
            }
        }
    }

    func prepareForStop(
        withReply reply: @escaping (String?) -> Void
    ) {
        let replyBox = XPCErrorReplyBox(reply)
        Task {
            do {
                try await runtime.prepareForStop()
                replyBox.reply(nil)
            } catch {
                replyBox.reply(error.localizedDescription)
            }
        }
    }

    func refreshQueueGeometry(
        withReply reply: @escaping (String?) -> Void
    ) {
        let replyBox = XPCErrorReplyBox(reply)
        Task {
            do {
                try await runtime.refreshQueueGeometry()
                replyBox.reply(nil)
            } catch {
                replyBox.reply(error.localizedDescription)
            }
        }
    }
}

private final class XPCConnectionBox: @unchecked Sendable {
    let connection: NSXPCConnection

    init(_ connection: NSXPCConnection) {
        self.connection = connection
    }
}

private final class XPCCompletionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    func perform(_ body: () -> Void) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        lock.unlock()
        body()
    }
}

final class XPCRequestDeadline: @unchecked Sendable {
    private let task: Task<Void, Never>

    init(
        timeout: Duration,
        action: @escaping @Sendable () -> Void
    ) {
        task = Task {
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            action()
        }
    }

    func cancel() {
        task.cancel()
    }

    deinit {
        task.cancel()
    }
}

private final class XPCSnapshotReplyBox: @unchecked Sendable {
    let reply: (Data?, String?) -> Void

    init(_ reply: @escaping (Data?, String?) -> Void) {
        self.reply = reply
    }
}

private final class XPCErrorReplyBox: @unchecked Sendable {
    let reply: (String?) -> Void

    init(_ reply: @escaping (String?) -> Void) {
        self.reply = reply
    }
}
