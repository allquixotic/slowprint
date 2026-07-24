import Foundation
import OSLog

public struct SlowprintConfiguration: Codable, Equatable, Sendable {
    public var destinationID: PrinterID?
    public var delay: PacingDelay
    public var pauseBasis: PauseBasis
    public var duplex: DuplexMode
    public var selectedValues: [PrinterSettingID: String]
    public var memorySpoolLimitBytes: Int
    public var serviceName: String

    public init(
        destinationID: PrinterID? = nil,
        delay: PacingDelay = .sixtySeconds,
        pauseBasis: PauseBasis = .sheet,
        duplex: DuplexMode = .simplex,
        selectedValues: [PrinterSettingID: String] = [:],
        memorySpoolLimitBytes: Int = 32 * 1_024 * 1_024,
        serviceName: String = "slowprint"
    ) {
        self.destinationID = destinationID
        self.delay = delay
        self.pauseBasis = pauseBasis
        self.duplex = duplex
        self.selectedValues = selectedValues
        self.memorySpoolLimitBytes = max(memorySpoolLimitBytes, 1_024 * 1_024)
        self.serviceName = serviceName.isEmpty ? "slowprint" : serviceName
    }

    public func reconciled(
        printers: [PrinterDescriptor],
        settings: [PrinterSettingDescriptor]
    ) -> Self {
        var copy = self
        if let destinationID,
           !printers.contains(where: { $0.id == destinationID })
        {
            copy.destinationID = printers.first?.id
        }

        let supported = Dictionary(
            uniqueKeysWithValues: settings.map { ($0.id, Set($0.choices.map(\.value))) }
        )
        copy.selectedValues = selectedValues.filter { id, value in
            supported[id]?.contains(value) == true
        }
        return copy
    }
}

public protocol ConfigurationPersisting: Sendable {
    func load() async -> SlowprintConfiguration
    func save(_ configuration: SlowprintConfiguration) async throws
}

public actor JSONConfigurationStore: ConfigurationPersisting {
    private static let logger = Logger(
        subsystem: "com.allquixotic.slowprint",
        category: "configuration"
    )
    private let url: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(url: URL) {
        self.url = url
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.decoder = JSONDecoder()
    }

    public func load() -> SlowprintConfiguration {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return SlowprintConfiguration()
        }
        do {
            let data = try Data(contentsOf: url)
            return try decoder.decode(SlowprintConfiguration.self, from: data)
        } catch {
            Self.logger.error("Ignoring invalid configuration: \(error.localizedDescription, privacy: .public)")
            return SlowprintConfiguration()
        }
    }

    public func save(_ configuration: SlowprintConfiguration) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let data = try encoder.encode(configuration)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    public static func applicationSupportURL(
        fileManager: FileManager = .default
    ) throws -> URL {
        let root = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return root
            .appending(component: "slowprint", directoryHint: .isDirectory)
            .appending(component: "configuration.json", directoryHint: .notDirectory)
    }
}
