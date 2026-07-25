import Foundation
import SlowprintAgentKit
import SlowprintCore
import SlowprintCUPS
import Testing

@Suite("V24 destination queue descriptor provider")
struct TestV24_DestinationQueueDescriptorProvider {
    @Test
    func configuredDestinationSelectsItsGeometry() async throws {
        let first = printer(id: "printer-a", name: "Printer A")
        let second = printer(id: "printer-b", name: "Printer B")
        let outputDirectory = FileManager.default.temporaryDirectory.appending(
            component: "slowprint-v24-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        let provider = DestinationQueueDescriptorProvider(
            catalog: FixedPrinterCatalog(printers: [first, second]),
            mediaProvider: MockMediaProvider(
                catalogs: [
                    first.id: catalog(margin: 12),
                    second.id: catalog(margin: 25),
                ]
            ),
            outputURL: outputDirectory.appending(
                component: "slowprint.ppd",
                directoryHint: .notDirectory
            )
        )

        let url = try await provider.prepare(
            configuration: SlowprintConfiguration(destinationID: second.id)
        )
        let text = try String(contentsOf: url, encoding: .isoLatin1)

        #expect(
            text.contains(
                "*ImageableArea Letter: \"25.0000 25.0000 587.0000 767.0000\""
            )
        )
        #expect(!text.contains("\"12.0000 12.0000 600.0000 780.0000\""))
    }

    private func printer(id: String, name: String) -> PrinterDescriptor {
        PrinterDescriptor(
            id: PrinterID(rawValue: id),
            name: name,
            displayName: name,
            uri: "ipp://\(id).local/ipp/print",
            makeAndModel: name,
            isDefault: false
        )
    }

    private func catalog(margin: Double) -> PrinterMediaCatalog {
        PrinterMediaCatalog(
            media: [
                PrinterMediaGeometry(
                    ppdName: "Letter",
                    displayName: "US Letter",
                    widthPoints: 612,
                    heightPoints: 792,
                    leftMarginPoints: margin,
                    bottomMarginPoints: margin,
                    rightMarginPoints: margin,
                    topMarginPoints: margin
                ),
            ],
            defaultMediaName: "Letter"
        )
    }
}

private struct FixedPrinterCatalog: PrinterCataloging {
    let printers: [PrinterDescriptor]

    func printers() async throws -> [PrinterDescriptor] {
        printers
    }
}

private struct MockMediaProvider: PrinterMediaGeometryProviding {
    let catalogs: [PrinterID: PrinterMediaCatalog]

    func mediaCatalog(for printer: PrinterDescriptor) async throws -> PrinterMediaCatalog {
        guard let catalog = catalogs[printer.id] else {
            throw DestinationQueueDescriptorError.unavailableDestination(printer.id)
        }
        return catalog
    }
}
