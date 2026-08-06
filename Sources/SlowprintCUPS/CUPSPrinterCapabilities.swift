import Foundation
import SlowprintCore

public struct CUPSPrinterCapabilityProvider: PrinterCapabilityProviding {
    public static let standardOptionNames = [
        "sides",
        "Duplex",
        "media-source",
        "InputSlot",
        "media-type",
        "MediaType",
        "print-quality",
        "cupsPrintQuality",
    ]

    public init() {}

    public func capabilities(
        for printer: PrinterDescriptor
    ) async throws -> RawPrinterCapabilities {
        try await Task.detached(priority: .utility) {
            let capabilities = try CUPSBridge.copyCapabilities(
                printerIdentifier: printer.id.rawValue,
                optionNames: Self.standardOptionNames
            )

            var supported: [String: [String]] = [:]
            var defaults: [String: String] = [:]
            var localizedLabels: [String: [String: String]] = [:]
            for capability in capabilities {
                if !capability.values.isEmpty {
                    supported[capability.name] = capability.values
                }
                if !capability.labels.isEmpty {
                    localizedLabels[capability.name] = capability.labels
                }
                if let defaultValue = capability.defaultValue {
                    defaults[capability.name] = defaultValue
                }
            }
            return RawPrinterCapabilities(
                printer: printer,
                supported: supported,
                defaults: defaults,
                localizedLabels: localizedLabels
            )
        }.value
    }
}
