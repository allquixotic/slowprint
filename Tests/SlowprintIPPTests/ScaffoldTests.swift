import Testing
@testable import SlowprintIPP

@Test
func ippModuleBuilds() {
    let message = IPPMessage(
        code: IPPOperation.getPrinterAttributes.rawValue,
        requestID: 1,
        groups: []
    )
    #expect(message.requestID == 1)
}
