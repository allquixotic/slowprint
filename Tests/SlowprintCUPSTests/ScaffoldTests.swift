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
