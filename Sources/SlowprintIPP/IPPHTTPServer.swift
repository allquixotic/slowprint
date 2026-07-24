import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix

public struct IPPServerConfiguration: Sendable {
    public var host: String
    public var port: Int
    public var memoryBodyLimitBytes: Int
    public var maximumBodyBytes: Int

    public init(
        host: String = "0.0.0.0",
        port: Int = 0,
        memoryBodyLimitBytes: Int = 32 * 1_024 * 1_024,
        maximumBodyBytes: Int = 1_024 * 1_024 * 1_024
    ) {
        self.host = host
        self.port = port
        self.memoryBodyLimitBytes = max(memoryBodyLimitBytes, 1_024 * 1_024)
        self.maximumBodyBytes = max(maximumBodyBytes, self.memoryBodyLimitBytes)
    }
}

public struct IPPServerEndpoint: Equatable, Sendable {
    public let host: String
    public let port: Int
    public var resourcePath: String { "/ipp/print" }

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }
}

public enum IPPServerError: Error, LocalizedError, Sendable {
    case missingBoundAddress
    case alreadyRunning
    case bodyTooLarge(maximum: Int)
    case invalidHTTP(String)

    public var errorDescription: String? {
        switch self {
        case .missingBoundAddress: "IPP listener bound without a local address."
        case .alreadyRunning: "IPP listener is already running."
        case let .bodyTooLarge(maximum): "IPP request exceeds \(maximum) bytes."
        case let .invalidHTTP(message): message
        }
    }
}

public struct IPPRequestProcessor: Sendable {
    private let service: IPPPrinterService

    public init(service: IPPPrinterService) {
        self.service = service
    }

    func process(_ storedBody: StoredHTTPBody) async -> Data {
        let requestID = storedBody.requestIDHint
        do {
            let body = try storedBody.load()
            storedBody.cleanup()
            let request = try IPPCodec.decode(body)
            let response = await service.handle(request)
            return try IPPCodec.encode(response)
        } catch {
            storedBody.cleanup()
            let response = IPPMessage(
                code: IPPStatus.clientErrorBadRequest.rawValue,
                requestID: requestID,
                groups: [
                    IPPAttributeGroup(
                        tag: .operationAttributes,
                        attributes: [
                            .init(name: "attributes-charset", tag: .charset, string: "utf-8"),
                            .init(
                                name: "attributes-natural-language",
                                tag: .naturalLanguage,
                                string: "en-us"
                            ),
                            .init(
                                name: "status-message",
                                tag: .textWithoutLanguage,
                                string: error.localizedDescription
                            ),
                        ]
                    ),
                ]
            )
            return (try? IPPCodec.encode(response)) ?? Data()
        }
    }
}

public actor IPPHTTPServer {
    private var group: MultiThreadedEventLoopGroup?
    private var channel: (any Channel)?

    public init() {}

    public func start(
        configuration: IPPServerConfiguration,
        processor: IPPRequestProcessor
    ) async throws -> IPPServerEndpoint {
        guard channel == nil, group == nil else {
            throw IPPServerError.alreadyRunning
        }

        let newGroup = MultiThreadedEventLoopGroup(numberOfThreads: 2)
        do {
            let bootstrap = ServerBootstrap(group: newGroup)
                .serverChannelOption(ChannelOptions.backlog, value: 256)
                .serverChannelOption(
                    ChannelOptions.socketOption(.so_reuseaddr),
                    value: 1
                )
                .childChannelInitializer { channel in
                    channel.pipeline.configureHTTPServerPipeline().flatMap {
                        channel.pipeline.addHandler(
                            IPPHTTPHandler(
                                processor: processor,
                                memoryLimit: configuration.memoryBodyLimitBytes,
                                maximumBodyBytes: configuration.maximumBodyBytes
                            )
                        )
                    }
                }
                .childChannelOption(
                    ChannelOptions.socketOption(.tcp_nodelay),
                    value: 1
                )

            let bound = try await bootstrap.bind(
                host: configuration.host,
                port: configuration.port
            ).get()
            guard let address = bound.localAddress, let port = address.port else {
                try await bound.close()
                throw IPPServerError.missingBoundAddress
            }
            group = newGroup
            channel = bound
            return IPPServerEndpoint(host: configuration.host, port: port)
        } catch {
            try await newGroup.shutdownGracefully()
            throw error
        }
    }

    public func stop() async throws {
        if let channel {
            try await channel.close()
            self.channel = nil
        }
        if let group {
            try await group.shutdownGracefully()
            self.group = nil
        }
    }
}

// SwiftNIO guarantees one handler instance is confined to one event loop.
// Mutable request state never crosses that loop; only Sendable processor/results do.
private final class IPPHTTPHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let processor: IPPRequestProcessor
    private let memoryLimit: Int
    private let maximumBodyBytes: Int
    private var requestHead: HTTPRequestHead?
    private var spool: HTTPBodySpool?
    private var rejection: Error?

    init(
        processor: IPPRequestProcessor,
        memoryLimit: Int,
        maximumBodyBytes: Int
    ) {
        self.processor = processor
        self.memoryLimit = memoryLimit
        self.maximumBodyBytes = maximumBodyBytes
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case let .head(head):
            requestHead = head
            rejection = validate(head)
            spool = HTTPBodySpool(
                memoryLimit: memoryLimit,
                maximumBodyBytes: maximumBodyBytes
            )
        case var .body(buffer):
            do {
                try spool?.append(&buffer)
            } catch {
                rejection = error
                spool?.abort()
                spool = nil
            }
        case .end:
            finishRequest(context: context)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        spool?.abort()
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        spool?.abort()
        spool = nil
        context.fireChannelInactive()
    }

    private func validate(_ head: HTTPRequestHead) -> Error? {
        guard head.method == .POST else {
            return IPPServerError.invalidHTTP("slowprint accepts HTTP POST only.")
        }
        guard head.uri == "/ipp/print" || head.uri.hasPrefix("/ipp/print?") else {
            return IPPServerError.invalidHTTP("Unknown slowprint IPP resource.")
        }
        guard head.headers["content-type"].contains(where: {
            $0.lowercased().hasPrefix("application/ipp")
        }) else {
            return IPPServerError.invalidHTTP("Content-Type must be application/ipp.")
        }
        return nil
    }

    private func finishRequest(context: ChannelHandlerContext) {
        defer {
            requestHead = nil
            spool = nil
        }

        if let rejection {
            self.rejection = nil
            writeHTTPError(rejection, context: context)
            return
        }
        let stored: StoredHTTPBody
        do {
            guard let value = try spool?.finish() else {
                throw IPPServerError.invalidHTTP("Request body is missing.")
            }
            stored = value
        } catch {
            writeHTTPError(
                error,
                context: context
            )
            return
        }

        let processor = processor
        let contextBox = NIOLoopBound(context, eventLoop: context.eventLoop)
        context.eventLoop.makeFutureWithTask {
            await processor.process(stored)
        }.whenSuccess { body in
            Self.writeIPPResponse(body, context: contextBox.value)
        }
    }

    private static func writeIPPResponse(_ body: Data, context: ChannelHandlerContext) {
        var headers = HTTPHeaders()
        headers.add(name: "content-type", value: "application/ipp")
        headers.add(name: "content-length", value: String(body.count))
        headers.add(name: "connection", value: "close")
        let head = HTTPResponseHead(version: .http1_1, status: .ok, headers: headers)
        context.write(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
        var buffer = context.channel.allocator.buffer(capacity: body.count)
        buffer.writeBytes(body)
        context.write(
            NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))),
            promise: nil
        )
        let channel = context.channel
        context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil))).whenComplete { _ in
            channel.close(promise: nil)
        }
    }

    private func writeHTTPError(_ error: Error, context: ChannelHandlerContext) {
        let body = Data(error.localizedDescription.utf8)
        var headers = HTTPHeaders()
        headers.add(name: "content-type", value: "text/plain; charset=utf-8")
        headers.add(name: "content-length", value: String(body.count))
        headers.add(name: "connection", value: "close")
        let status: HTTPResponseStatus
        if case IPPServerError.bodyTooLarge = error {
            status = .payloadTooLarge
        } else {
            status = .badRequest
        }
        let head = HTTPResponseHead(version: .http1_1, status: status, headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        var buffer = context.channel.allocator.buffer(capacity: body.count)
        buffer.writeBytes(body)
        context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
        let channel = context.channel
        context.writeAndFlush(wrapOutboundOut(.end(nil))).whenComplete { _ in
            channel.close(promise: nil)
        }
    }
}

private final class HTTPBodySpool {
    private let memoryLimit: Int
    private let maximumBodyBytes: Int
    private var memory = Data()
    private var fileURL: URL?
    private var fileHandle: FileHandle?
    private var byteCount = 0

    init(memoryLimit: Int, maximumBodyBytes: Int) {
        self.memoryLimit = memoryLimit
        self.maximumBodyBytes = maximumBodyBytes
        memory.reserveCapacity(min(memoryLimit, 1_024 * 1_024))
    }

    func append(_ buffer: inout ByteBuffer) throws {
        let count = buffer.readableBytes
        guard byteCount + count <= maximumBodyBytes else {
            throw IPPServerError.bodyTooLarge(maximum: maximumBodyBytes)
        }
        guard let bytes = buffer.readBytes(length: count) else {
            throw IPPServerError.invalidHTTP("Could not read HTTP body bytes.")
        }
        byteCount += count
        let data = Data(bytes)

        if fileHandle == nil, byteCount > memoryLimit {
            try spillToFile()
        }
        if let fileHandle {
            try fileHandle.write(contentsOf: data)
        } else {
            memory.append(data)
        }
    }

    func finish() throws -> StoredHTTPBody {
        if let fileHandle, let fileURL {
            try fileHandle.close()
            self.fileHandle = nil
            return StoredHTTPBody(storage: .file(fileURL))
        }
        return StoredHTTPBody(storage: .memory(memory))
    }

    func abort() {
        try? fileHandle?.close()
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        fileHandle = nil
        self.fileURL = nil
        memory.removeAll(keepingCapacity: false)
    }

    private func spillToFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(component: "slowprint-http-\(UUID().uuidString).ipp")
        guard FileManager.default.createFile(
            atPath: url.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        ) else {
            throw IPPServerError.invalidHTTP("Could not create secure request spool.")
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            if !memory.isEmpty {
                try handle.write(contentsOf: memory)
                memory.removeAll(keepingCapacity: false)
            }
            fileURL = url
            fileHandle = handle
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

struct StoredHTTPBody: Sendable {
    enum Storage: Sendable {
        case memory(Data)
        case file(URL)
    }

    let storage: Storage

    func load() throws -> Data {
        switch storage {
        case let .memory(data): data
        case let .file(url): try Data(contentsOf: url, options: .mappedIfSafe)
        }
    }

    func cleanup() {
        guard case let .file(url) = storage else { return }
        try? FileManager.default.removeItem(at: url)
    }

    var requestIDHint: UInt32 {
        guard let data = try? load(), data.count >= 8 else { return 1 }
        return data[4 ..< 8].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
}
