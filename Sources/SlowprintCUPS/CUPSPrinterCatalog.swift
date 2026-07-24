import CCUPSBridge
import Foundation
import SlowprintCore

public struct CUPSPrinterCatalog: PrinterCataloging {
    public init() {}

    public func printers() async throws -> [PrinterDescriptor] {
        try await Task.detached(priority: .utility) {
            try Self.copyPrinters()
        }.value
    }

    private static func copyPrinters() throws -> [PrinterDescriptor] {
        var list = SPPrinterList()
        var errorPointer: UnsafeMutablePointer<CChar>?
        defer {
            sp_free_printers(&list)
            sp_free_error(errorPointer)
        }

        guard sp_copy_printers(&list, &errorPointer) != 0 else {
            throw CUPSBridgeSupport.bridgeError(errorPointer)
        }
        guard list.count == 0 || list.items != nil else {
            throw CUPSError.invalidBridgeData("nonzero printer count has null items")
        }

        var printers: [PrinterDescriptor] = []
        printers.reserveCapacity(Int(list.count))
        if let items = list.items {
            for index in 0 ..< Int(list.count) {
                let item = items[index]
                guard let identifier = CUPSBridgeSupport.string(item.identifier),
                      let name = CUPSBridgeSupport.string(item.name)
                else {
                    continue
                }
                printers.append(
                    PrinterDescriptor(
                        id: PrinterID(rawValue: identifier),
                        name: name,
                        displayName: CUPSBridgeSupport.string(item.display_name) ?? name,
                        uri: CUPSBridgeSupport.string(item.uri),
                        makeAndModel: CUPSBridgeSupport.string(item.make_and_model),
                        isDefault: item.is_default != 0
                    )
                )
            }
        }
        return DestinationCatalog.eligible(from: printers)
    }
}
