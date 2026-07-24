import Foundation

public enum PayloadSnapshot: Sendable {
    case memory(Data)
    case file(URL)

    public var byteCount: Int {
        switch self {
        case let .memory(data): data.count
        case let .file(url):
            (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
    }
}

public actor SourcePayload {
    private enum Storage {
        case memory(Data)
        case file(URL, owned: Bool)
        case cleaned
    }

    private var storage: Storage

    private init(storage: Storage) {
        self.storage = storage
    }

    public static func create(
        data: consuming Data,
        memoryLimitBytes: Int,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) throws -> SourcePayload {
        if data.count <= memoryLimitBytes {
            return SourcePayload(storage: .memory(data))
        }

        let url = temporaryDirectory
            .appending(component: "slowprint-\(UUID().uuidString).pdf", directoryHint: .notDirectory)
        let created = FileManager.default.createFile(
            atPath: url.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        )
        guard created else {
            throw SlowprintCoreError.payloadCreationFailed(url.path)
        }
        return SourcePayload(storage: .file(url, owned: true))
    }

    public static func existingFile(
        _ url: URL,
        owned: Bool = false
    ) -> SourcePayload {
        SourcePayload(storage: .file(url, owned: owned))
    }

    public func snapshot() throws -> PayloadSnapshot {
        switch storage {
        case let .memory(data): .memory(data)
        case let .file(url, _): .file(url)
        case .cleaned: throw SlowprintCoreError.payloadAlreadyCleaned
        }
    }

    public func cleanup() throws {
        switch storage {
        case let .file(url, owned) where owned:
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            storage = .cleaned
        case .memory, .file:
            storage = .cleaned
        case .cleaned:
            return
        }
    }
}
