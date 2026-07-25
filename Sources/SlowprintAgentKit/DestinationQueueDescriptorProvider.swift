import Foundation
import SlowprintCore
import SlowprintCUPS

public protocol AgentQueueDescriptorPreparing: Sendable {
    func prepare(
        configuration: SlowprintConfiguration
    ) async throws -> URL
}

public enum DestinationQueueDescriptorError: Error, LocalizedError, Sendable {
    case noDestinations
    case unavailableDestination(PrinterID)

    public var errorDescription: String? {
        switch self {
        case .noDestinations:
            "No real printer is available to supply safe page margins."
        case let .unavailableDestination(id):
            "The selected printer \(id.rawValue) is unavailable, so slowprint cannot advertise safe page margins."
        }
    }
}

public struct DestinationQueueDescriptorProvider: AgentQueueDescriptorPreparing {
    private let catalog: any PrinterCataloging
    private let mediaProvider: any PrinterMediaGeometryProviding
    private let outputURL: URL

    public init(
        catalog: any PrinterCataloging,
        mediaProvider: any PrinterMediaGeometryProviding,
        outputURL: URL
    ) {
        self.catalog = catalog
        self.mediaProvider = mediaProvider
        self.outputURL = outputURL
    }

    public func prepare(
        configuration: SlowprintConfiguration
    ) async throws -> URL {
        let printers = try await catalog.printers()
        guard !printers.isEmpty else {
            throw DestinationQueueDescriptorError.noDestinations
        }
        let destinationID = configuration.destinationID ?? printers.first?.id
        guard let destinationID,
              let printer = printers.first(where: { $0.id == destinationID })
        else {
            throw DestinationQueueDescriptorError.unavailableDestination(
                configuration.destinationID ?? PrinterID(rawValue: "none")
            )
        }

        let catalog = try await mediaProvider.mediaCatalog(for: printer)
        let descriptor = try SlowprintQueueDescriptor.make(
            media: catalog.media,
            defaultMediaName: catalog.defaultMediaName
        )
        let outputURL = outputURL
        try await Task.detached(priority: .utility) {
            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try descriptor.write(to: outputURL, options: .atomic)
            try fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: outputURL.path
            )
        }.value
        return outputURL
    }
}
