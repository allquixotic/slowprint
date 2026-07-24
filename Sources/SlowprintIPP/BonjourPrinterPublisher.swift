import Foundation

@MainActor
public final class BonjourPrinterPublisher {
    private var service: NetService?
    public private(set) var publishedName: String?

    public init() {}

    public func publish(
        name: String,
        port: Int,
        uuid: UUID
    ) {
        stop()
        let service = NetService(
            domain: "local.",
            type: "_ipp._tcp.",
            name: name,
            port: Int32(port)
        )
        let record: [String: Data] = [
            "txtvers": Data("1".utf8),
            "qtotal": Data("1".utf8),
            "rp": Data("ipp/print".utf8),
            "ty": Data("slowprint Virtual IPP Printer".utf8),
            "product": Data("(slowprint)".utf8),
            "note": Data("Paced virtual printer".utf8),
            "pdl": Data("application/pdf".utf8),
            "Color": Data("T".utf8),
            "Duplex": Data("T".utf8),
            "UUID": Data(uuid.uuidString.lowercased().utf8),
        ]
        service.setTXTRecord(NetService.data(fromTXTRecord: record))
        service.publish(options: [.noAutoRename])
        self.service = service
        publishedName = name
    }

    public func stop() {
        service?.stop()
        service = nil
        publishedName = nil
    }
}
