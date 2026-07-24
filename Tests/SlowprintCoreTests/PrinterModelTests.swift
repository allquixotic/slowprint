import Foundation
import Testing
@testable import SlowprintCore

@Suite("Printer models and adapters")
struct PrinterModelTests {
    @Test
    func destinationCatalogFiltersEverySlowprintIdentitySurface() {
        let safe = printer(id: "hp-id", name: "hp", display: "Office HP")
        let printers = [
            safe,
            printer(id: "slowprint-id", name: "queue-a", display: "A"),
            printer(id: "b", name: "SlowPrint", display: "B"),
            printer(id: "c", name: "queue-c", display: "slowprint virtual"),
            printer(
                id: "d",
                name: "queue-d",
                display: "D",
                uri: "ipp://localhost/slowprint"
            ),
            printer(
                id: "e",
                name: "queue-e",
                display: "E",
                model: "slowprint Virtual IPP Printer"
            ),
        ]

        #expect(DestinationCatalog.eligible(from: printers) == [safe])
    }

    @Test
    func defaultPrinterSortsFirst() {
        let alpha = printer(id: "a", name: "a", display: "Alpha")
        let zulu = printer(id: "z", name: "z", display: "Zulu", isDefault: true)
        #expect(DestinationCatalog.eligible(from: [alpha, zulu]).map(\.id) == [zulu.id, alpha.id])
    }

    @Test
    func genericAdapterMapsStandardCapabilitiesAndLabels() {
        let capabilities = RawPrinterCapabilities(
            printer: printer(id: "p", name: "p", display: "Printer"),
            supported: [
                "media-source": ["auto", "tray-2"],
                "media-type": ["stationery", "cardstock"],
                "print-quality": ["3", "4", "5"],
                "sides": DuplexMode.allCases.map(\.rawValue),
            ],
            defaults: ["print-quality": "4"],
            localizedLabels: ["media-source": ["tray-2": "Second tray"]]
        )
        let settings = GenericAirPrintAdapter().settings(for: capabilities)

        #expect(settings.map(\.category) == [.duplex, .tray, .mediaType, .quality])
        let tray = settings.first { $0.category == .tray }
        #expect(tray?.choices.last?.label == "Second tray")
        let quality = settings.first { $0.category == .quality }
        #expect(quality?.choices.map(\.label) == ["Draft / Econo", "Normal", "High / Best"])
        #expect(quality?.defaultValue == "4")
    }

    @Test
    func hpAdapterWinsAndLocalizesAliases() {
        let capabilities = RawPrinterCapabilities(
            printer: printer(
                id: "hp",
                name: "hp",
                display: "HP",
                model: "HP Color LaserJet Pro"
            ),
            supported: ["media-source": ["auto", "tray-1", "tray-2"]]
        )
        let adapter = PrinterAdapterRegistry.standard.adapter(for: capabilities)
        #expect(adapter.id == PrinterAdapterID(rawValue: "hp-airprint"))
        let choices = adapter.settings(for: capabilities).first?.choices.map(\.label)
        #expect(choices == ["Printer auto-select", "Tray 1", "Tray 2"])
    }

    @Test
    func unknownValuesPassThroughWithoutGuessing() {
        let capabilities = RawPrinterCapabilities(
            printer: printer(id: "x", name: "x", display: "Unknown"),
            supported: ["media-type": ["vendor-polymer-120"]]
        )
        let setting = GenericAirPrintAdapter().settings(for: capabilities).first
        #expect(setting?.choices.first?.value == "vendor-polymer-120")
        #expect(setting?.choices.first?.label == "Vendor Polymer 120")
    }

    private func printer(
        id: String,
        name: String,
        display: String,
        uri: String? = nil,
        model: String? = nil,
        isDefault: Bool = false
    ) -> PrinterDescriptor {
        PrinterDescriptor(
            id: PrinterID(rawValue: id),
            name: name,
            displayName: display,
            uri: uri,
            makeAndModel: model,
            isDefault: isDefault
        )
    }
}
