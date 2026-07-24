import CCUPSBridge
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
            try Self.copyCapabilities(for: printer)
        }.value
    }

    private static func copyCapabilities(
        for printer: PrinterDescriptor
    ) throws -> RawPrinterCapabilities {
        let names = OwnedCStringArray(standardOptionNames)
        var list = SPCapabilityList()
        var errorPointer: UnsafeMutablePointer<CChar>?
        defer {
            sp_free_capabilities(&list)
            sp_free_error(errorPointer)
        }

        let success = printer.id.rawValue.withCString { printerID in
            names.pointers.withUnsafeBufferPointer { nameBuffer in
                sp_copy_capabilities(
                    printerID,
                    nameBuffer.baseAddress,
                    nameBuffer.count,
                    &list,
                    &errorPointer
                )
            }
        }
        guard success != 0 else {
            throw CUPSBridgeSupport.bridgeError(errorPointer)
        }

        var supported: [String: [String]] = [:]
        var defaults: [String: String] = [:]
        var localizedLabels: [String: [String: String]] = [:]
        if let items = list.items {
            for itemIndex in 0 ..< Int(list.count) {
                let item = items[itemIndex]
                guard let name = CUPSBridgeSupport.string(item.name) else { continue }
                var values: [String] = []
                var labels: [String: String] = [:]
                if let valuePointers = item.values {
                    for valueIndex in 0 ..< Int(item.value_count) {
                        guard let value = CUPSBridgeSupport.string(valuePointers[valueIndex])
                        else { continue }
                        values.append(value)
                        if let labelPointers = item.labels,
                           let label = CUPSBridgeSupport.string(labelPointers[valueIndex])
                        {
                            labels[value] = label
                        }
                    }
                }
                if !values.isEmpty {
                    supported[name] = values
                }
                if !labels.isEmpty {
                    localizedLabels[name] = labels
                }
                if let defaultValue = CUPSBridgeSupport.string(item.default_value) {
                    defaults[name] = defaultValue
                }
            }
        }
        return RawPrinterCapabilities(
            printer: printer,
            supported: supported,
            defaults: defaults,
            localizedLabels: localizedLabels
        )
    }
}
