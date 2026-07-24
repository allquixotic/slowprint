import Testing
@testable import SlowprintCore

@Test
func coreModuleBuilds() {
    #expect(DuplexMode.simplex.isDuplex == false)
}
