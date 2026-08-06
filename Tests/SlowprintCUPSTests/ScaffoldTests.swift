import Testing
@testable import SlowprintCUPS

@Test
func cupsBridgeLinks() {
    #expect(!SlowprintCUPSModule.runtimeVersion.isEmpty)
}

@Test
func catalogNeverReturnsSlowprintAsDestination() async throws {
    let printers = try await CUPSPrinterCatalog().printers()
    #expect(printers.allSatisfy { !$0.identifiesSlowprint })
}

/// Exercises the live capability and media paths of the Swift CUPS bridge
/// (scheduler connection, destination info, and fixed-size media-name decode)
/// against whatever destination this machine has configured.
@Test
func liveCapabilitiesAndMediaDecodeForConfiguredDestination() async throws {
    let printers = try await CUPSPrinterCatalog().printers()
    guard let printer = printers.first(where: \.isDefault) ?? printers.first else {
        return
    }

    let capabilities = try await CUPSPrinterCapabilityProvider().capabilities(for: printer)
    #expect(capabilities.printer.id == printer.id)

    do {
        let catalog = try await CUPSPrinterMediaGeometryProvider().mediaCatalog(for: printer)
        #expect(!catalog.media.isEmpty)
        #expect(catalog.media.contains { $0.ppdName == catalog.defaultMediaName })
        for media in catalog.media {
            #expect(media.widthPoints > 0)
            #expect(media.heightPoints > 0)
        }
    } catch let error as QueueDescriptorError {
        #expect(error == .noMedia)
    }
}
