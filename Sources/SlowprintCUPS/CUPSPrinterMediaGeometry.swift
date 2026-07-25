import CCUPSBridge
import Foundation
import SlowprintCore

public struct PrinterMediaGeometry: Equatable, Sendable {
    public let ppdName: String
    public let displayName: String
    public let widthPoints: Double
    public let heightPoints: Double
    public let leftMarginPoints: Double
    public let bottomMarginPoints: Double
    public let rightMarginPoints: Double
    public let topMarginPoints: Double

    public init(
        ppdName: String,
        displayName: String,
        widthPoints: Double,
        heightPoints: Double,
        leftMarginPoints: Double,
        bottomMarginPoints: Double,
        rightMarginPoints: Double,
        topMarginPoints: Double
    ) {
        self.ppdName = ppdName
        self.displayName = displayName
        self.widthPoints = widthPoints
        self.heightPoints = heightPoints
        self.leftMarginPoints = leftMarginPoints
        self.bottomMarginPoints = bottomMarginPoints
        self.rightMarginPoints = rightMarginPoints
        self.topMarginPoints = topMarginPoints
    }
}

public struct PrinterMediaCatalog: Equatable, Sendable {
    public let media: [PrinterMediaGeometry]
    public let defaultMediaName: String

    public init(media: [PrinterMediaGeometry], defaultMediaName: String) {
        self.media = media
        self.defaultMediaName = defaultMediaName
    }
}

public protocol PrinterMediaGeometryProviding: Sendable {
    func mediaCatalog(for printer: PrinterDescriptor) async throws -> PrinterMediaCatalog
}

public struct CUPSPrinterMediaGeometryProvider: PrinterMediaGeometryProviding {
    private static let pointsPerHundredthMillimeter = 72.0 / 2_540.0

    public init() {}

    public func mediaCatalog(
        for printer: PrinterDescriptor
    ) async throws -> PrinterMediaCatalog {
        try await Task.detached(priority: .utility) {
            try Self.copyMediaCatalog(for: printer)
        }.value
    }

    private static func copyMediaCatalog(
        for printer: PrinterDescriptor
    ) throws -> PrinterMediaCatalog {
        var list = SPMediaList()
        var errorPointer: UnsafeMutablePointer<CChar>?
        defer {
            sp_free_media(&list)
            sp_free_error(errorPointer)
        }

        let success = printer.id.rawValue.withCString { printerID in
            sp_copy_media(printerID, &list, &errorPointer)
        }
        guard success != 0 else {
            throw CUPSBridgeSupport.bridgeError(errorPointer)
        }
        guard let items = list.items, list.count > 0 else {
            throw QueueDescriptorError.noMedia
        }

        var media: [PrinterMediaGeometry] = []
        var defaultMediaName: String?
        for index in 0 ..< Int(list.count) {
            let item = items[index]
            guard let ppdName = CUPSBridgeSupport.string(item.ppd_name),
                  let displayName = CUPSBridgeSupport.string(item.display_name)
            else {
                throw CUPSError.operation("Printer returned an invalid media name.")
            }
            let geometry = PrinterMediaGeometry(
                ppdName: ppdName,
                displayName: displayName,
                widthPoints: points(item.width),
                heightPoints: points(item.length),
                leftMarginPoints: points(item.left),
                bottomMarginPoints: points(item.bottom),
                rightMarginPoints: points(item.right),
                topMarginPoints: points(item.top)
            )
            media.append(geometry)
            if item.is_default != 0 {
                defaultMediaName = ppdName
            }
        }

        return PrinterMediaCatalog(
            media: media,
            defaultMediaName: defaultMediaName ?? media[0].ppdName
        )
    }

    private static func points(_ hundredthsOfMillimeter: Int32) -> Double {
        Double(hundredthsOfMillimeter) * pointsPerHundredthMillimeter
    }
}

public enum QueueDescriptorError: Error, Equatable, LocalizedError, Sendable {
    case noMedia
    case invalidGeometry(String)
    case duplicateMediaName(String)
    case invalidDefault(String)
    case cannotEncode

    public var errorDescription: String? {
        switch self {
        case .noMedia:
            "The selected printer reports no usable paper geometry."
        case let .invalidGeometry(name):
            "The selected printer reports invalid imageable bounds for \(name)."
        case let .duplicateMediaName(name):
            "The selected printer reports duplicate paper name \(name)."
        case let .invalidDefault(name):
            "The selected printer's default paper \(name) is unavailable."
        case .cannotEncode:
            "The generated slowprint queue descriptor could not be encoded."
        }
    }
}

public enum SlowprintQueueDescriptor {
    public static func make(
        media: [PrinterMediaGeometry],
        defaultMediaName: String
    ) throws -> Data {
        guard !media.isEmpty else {
            throw QueueDescriptorError.noMedia
        }

        let normalized = try media.map(normalize)
        let normalizedDefaultMediaName = ppdKeyword(defaultMediaName)
        var names = Set<String>()
        for item in normalized where !names.insert(item.ppdName).inserted {
            throw QueueDescriptorError.duplicateMediaName(item.ppdName)
        }
        guard names.contains(normalizedDefaultMediaName) else {
            throw QueueDescriptorError.invalidDefault(defaultMediaName)
        }

        var lines = [
            "*PPD-Adobe: \"4.3\"",
            "*FormatVersion: \"4.3\"",
            "*FileVersion: \"1.1\"",
            "*LanguageVersion: English",
            "*LanguageEncoding: ISOLatin1",
            "*PSVersion: \"(3010.000) 0\"",
            "*LanguageLevel: \"3\"",
            "*FileSystem: False",
            "*PCFileName: \"slowprnt.ppd\"",
            "*Manufacturer: \"slowprint\"",
            "*ModelName: \"slowprint\"",
            "*Product: \"(slowprint)\"",
            "*NickName: \"slowprint - paced PDF\"",
            "*ShortNickName: \"slowprint\"",
            "*ColorDevice: True",
            "*cupsVersion: 2.3",
            "*cupsSNMPSupplies: False",
            "*cupsSingleFile: True",
            "*APSupplies: \"https://github.com/allquixotic/slowprint\"",
            "*cupsFilter2: \"application/vnd.cups-pdf application/pdf 10 -\"",
            "*OpenUI *PageSize/Media Size: PickOne",
            "*OrderDependency: 10 AnySetup *PageSize",
            "*DefaultPageSize: \(normalizedDefaultMediaName)",
        ]
        lines.append(contentsOf: normalized.map { item in
            "*PageSize \(item.ppdName)/\(item.displayName): " +
                "\"<</PageSize[\(format(item.widthPoints)) " +
                "\(format(item.heightPoints))]>>setpagedevice\""
        })
        lines.append(contentsOf: [
            "*CloseUI: *PageSize",
            "*OpenUI *PageRegion/Media Size: PickOne",
            "*OrderDependency: 10 AnySetup *PageRegion",
            "*DefaultPageRegion: \(normalizedDefaultMediaName)",
        ])
        lines.append(contentsOf: normalized.map { item in
            "*PageRegion \(item.ppdName)/\(item.displayName): " +
                "\"<</PageSize[\(format(item.widthPoints)) " +
                "\(format(item.heightPoints))]>>setpagedevice\""
        })
        lines.append(contentsOf: [
            "*CloseUI: *PageRegion",
            "*DefaultImageableArea: \(normalizedDefaultMediaName)",
            "*DefaultPaperDimension: \(normalizedDefaultMediaName)",
        ])
        for item in normalized {
            lines.append(
                "*PaperDimension \(item.ppdName): " +
                    "\"\(format(item.widthPoints)) \(format(item.heightPoints))\""
            )
            lines.append(
                "*ImageableArea \(item.ppdName): " +
                    "\"\(format(item.leftMarginPoints)) " +
                    "\(format(item.bottomMarginPoints)) " +
                    "\(format(item.widthPoints - item.rightMarginPoints)) " +
                    "\(format(item.heightPoints - item.topMarginPoints))\""
            )
        }
        lines.append(contentsOf: [
            "*OpenUI *Duplex/2-Sided Printing: PickOne",
            "*OrderDependency: 10 AnySetup *Duplex",
            "*DefaultDuplex: None",
            "*Duplex None/Off (1-Sided): \"<</Duplex false>>setpagedevice\"",
            "*Duplex DuplexNoTumble/Long-Edge (Portrait): \"<</Duplex true/Tumble false>>setpagedevice\"",
            "*Duplex DuplexTumble/Short-Edge (Landscape): \"<</Duplex true/Tumble true>>setpagedevice\"",
            "*CloseUI: *Duplex",
            "*DefaultResolution: 300dpi",
            "*OpenUI *cupsPrintQuality/Print Quality: PickOne",
            "*OrderDependency: 10 AnySetup *cupsPrintQuality",
            "*DefaultcupsPrintQuality: Normal",
            "*cupsPrintQuality Draft/Draft: \"<</HWResolution[300 300]>>setpagedevice\"",
            "*cupsPrintQuality Normal/Normal: \"<</HWResolution[300 300]>>setpagedevice\"",
            "*cupsPrintQuality High/High: \"<</HWResolution[300 300]>>setpagedevice\"",
            "*CloseUI: *cupsPrintQuality",
            "*End",
            "",
        ])

        guard let data = lines.joined(separator: "\n").data(using: .isoLatin1) else {
            throw QueueDescriptorError.cannotEncode
        }
        return data
    }

    private static func normalize(
        _ media: PrinterMediaGeometry
    ) throws -> PrinterMediaGeometry {
        let name = ppdKeyword(media.ppdName)
        let values = [
            media.widthPoints,
            media.heightPoints,
            media.leftMarginPoints,
            media.bottomMarginPoints,
            media.rightMarginPoints,
            media.topMarginPoints,
        ]
        guard !name.isEmpty,
              values.allSatisfy(\.isFinite),
              media.widthPoints > 0,
              media.heightPoints > 0,
              media.leftMarginPoints >= 0,
              media.bottomMarginPoints >= 0,
              media.rightMarginPoints >= 0,
              media.topMarginPoints >= 0,
              media.leftMarginPoints + media.rightMarginPoints < media.widthPoints,
              media.bottomMarginPoints + media.topMarginPoints < media.heightPoints
        else {
            throw QueueDescriptorError.invalidGeometry(media.ppdName)
        }
        return PrinterMediaGeometry(
            ppdName: name,
            displayName: ppdLabel(media.displayName),
            widthPoints: media.widthPoints,
            heightPoints: media.heightPoints,
            leftMarginPoints: media.leftMarginPoints,
            bottomMarginPoints: media.bottomMarginPoints,
            rightMarginPoints: media.rightMarginPoints,
            topMarginPoints: media.topMarginPoints
        )
    }

    private static func ppdKeyword(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "._-")
        )
        let scalars = value.unicodeScalars.map { scalar -> Character in
            allowed.contains(scalar) && scalar.isASCII ? Character(String(scalar)) : "_"
        }
        return String(scalars.prefix(40))
    }

    private static func ppdLabel(_ value: String) -> String {
        String(
            value.unicodeScalars.map { scalar -> Character in
                let isPrintableASCII = scalar.isASCII && scalar.value >= 32
                    && scalar.value < 127
                let isDelimiter = scalar == "/" || scalar == ":" || scalar == "\""
                return isPrintableASCII && !isDelimiter
                    ? Character(String(scalar))
                    : " "
            }
        )
    }

    private static func format(_ value: Double) -> String {
        String(
            format: "%.4f",
            locale: Locale(identifier: "en_US_POSIX"),
            value
        )
    }
}
