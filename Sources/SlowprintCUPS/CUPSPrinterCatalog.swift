import Foundation
import SlowprintCore

public struct CUPSPrinterCatalog: PrinterCataloging {
    public init() {}

    public func printers() async throws -> [PrinterDescriptor] {
        try await Task.detached(priority: .utility) {
            let printers = try CUPSBridge.copyPrinters().map { printer in
                PrinterDescriptor(
                    id: PrinterID(rawValue: printer.identifier),
                    name: printer.name,
                    displayName: printer.displayName ?? printer.name,
                    uri: printer.uri,
                    makeAndModel: printer.makeAndModel,
                    isDefault: printer.isDefault
                )
            }
            return DestinationCatalog.eligible(from: printers)
        }.value
    }
}
