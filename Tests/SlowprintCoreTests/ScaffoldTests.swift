import Testing
@testable import SlowprintCore

@Test
func coreModuleBuilds() {
    #expect(SlowprintCoreModule.self == SlowprintCoreModule.self)
}
