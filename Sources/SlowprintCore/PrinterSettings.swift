import Foundation

public enum PrinterSettingCategory: String, Codable, Sendable {
    case duplex
    case tray
    case mediaType
    case quality
    case vendor
}

public struct PrinterSettingChoice: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { value }
    public let value: String
    public let label: String

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

public struct PrinterSettingDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: PrinterSettingID
    public let wireName: String
    public let label: String
    public let category: PrinterSettingCategory
    public let choices: [PrinterSettingChoice]
    public let defaultValue: String?

    public init(
        id: PrinterSettingID,
        wireName: String,
        label: String,
        category: PrinterSettingCategory,
        choices: [PrinterSettingChoice],
        defaultValue: String?
    ) {
        self.id = id
        self.wireName = wireName
        self.label = label
        self.category = category
        self.choices = choices
        self.defaultValue = defaultValue
    }
}

public struct RawPrinterCapabilities: Codable, Equatable, Sendable {
    public let printer: PrinterDescriptor
    public let supported: [String: [String]]
    public let defaults: [String: String]
    public let localizedLabels: [String: [String: String]]

    public init(
        printer: PrinterDescriptor,
        supported: [String: [String]],
        defaults: [String: String] = [:],
        localizedLabels: [String: [String: String]] = [:]
    ) {
        self.printer = printer
        self.supported = supported
        self.defaults = defaults
        self.localizedLabels = localizedLabels
    }

    public func localizedLabel(option: String, value: String) -> String? {
        localizedLabels[option]?[value]
    }

    public func values(for aliases: [String]) -> (wireName: String, values: [String])? {
        for alias in aliases {
            if let values = supported[alias], !values.isEmpty {
                return (alias, values)
            }
        }
        return nil
    }
}

public protocol PrinterSettingAdapter: Sendable {
    var id: PrinterAdapterID { get }
    var priority: Int { get }
    func matches(_ capabilities: RawPrinterCapabilities) -> Bool
    func settings(
        for capabilities: RawPrinterCapabilities
    ) -> [PrinterSettingDescriptor]
}

public struct GenericAirPrintAdapter: PrinterSettingAdapter {
    public let id = PrinterAdapterID(rawValue: "generic-airprint")
    public let priority = Int.min

    public init() {}

    public func matches(_ capabilities: RawPrinterCapabilities) -> Bool {
        true
    }

    public func settings(
        for capabilities: RawPrinterCapabilities
    ) -> [PrinterSettingDescriptor] {
        var settings: [PrinterSettingDescriptor] = []

        append(
            aliases: ["sides", "Duplex"],
            id: "duplex",
            label: "Two-sided",
            category: .duplex,
            capabilities: capabilities,
            to: &settings
        )
        append(
            aliases: ["media-source", "InputSlot"],
            id: "tray",
            label: "Paper tray",
            category: .tray,
            capabilities: capabilities,
            to: &settings
        )
        append(
            aliases: ["media-type", "MediaType"],
            id: "media-type",
            label: "Paper type",
            category: .mediaType,
            capabilities: capabilities,
            to: &settings
        )
        append(
            aliases: ["print-quality", "cupsPrintQuality"],
            id: "quality",
            label: "Quality",
            category: .quality,
            capabilities: capabilities,
            to: &settings
        )
        return settings
    }

    private func append(
        aliases: [String],
        id: String,
        label: String,
        category: PrinterSettingCategory,
        capabilities: RawPrinterCapabilities,
        to settings: inout [PrinterSettingDescriptor]
    ) {
        guard let capability = capabilities.values(for: aliases) else { return }
        let choices = capability.values.map {
            PrinterSettingChoice(
                value: $0,
                label: capabilities.localizedLabel(
                    option: capability.wireName,
                    value: $0
                ) ?? Self.label(for: $0, category: category)
            )
        }
        let fallbackDefault = aliases.lazy.compactMap { capabilities.defaults[$0] }.first
        settings.append(
            PrinterSettingDescriptor(
                id: PrinterSettingID(rawValue: id),
                wireName: capability.wireName,
                label: label,
                category: category,
                choices: choices,
                defaultValue: fallbackDefault
            )
        )
    }

    public static func label(
        for value: String,
        category: PrinterSettingCategory
    ) -> String {
        switch (category, value.lowercased()) {
        case (.quality, "3"), (.quality, "draft"), (.quality, "econo"):
            "Draft / Econo"
        case (.quality, "4"), (.quality, "normal"):
            "Normal"
        case (.quality, "5"), (.quality, "high"), (.quality, "best"):
            "High / Best"
        case (.duplex, DuplexMode.simplex.rawValue):
            DuplexMode.simplex.label
        case (.duplex, DuplexMode.longEdge.rawValue):
            DuplexMode.longEdge.label
        case (.duplex, DuplexMode.shortEdge.rawValue):
            DuplexMode.shortEdge.label
        default:
            value
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }
}

public struct HPPrinterAdapter: PrinterSettingAdapter {
    public let id = PrinterAdapterID(rawValue: "hp-airprint")
    public let priority = 100
    private let generic = GenericAirPrintAdapter()

    public init() {}

    public func matches(_ capabilities: RawPrinterCapabilities) -> Bool {
        let evidence = [
            capabilities.printer.makeAndModel ?? "",
            capabilities.printer.name,
            capabilities.printer.uri ?? "",
        ].joined(separator: " ")
        return evidence.localizedCaseInsensitiveContains("HP")
            || evidence.localizedCaseInsensitiveContains("Hewlett-Packard")
    }

    public func settings(
        for capabilities: RawPrinterCapabilities
    ) -> [PrinterSettingDescriptor] {
        generic.settings(for: capabilities).map { setting in
            let choices = setting.choices.map { choice in
                PrinterSettingChoice(
                    value: choice.value,
                    label: Self.hpLabel(choice.value, fallback: choice.label)
                )
            }
            return PrinterSettingDescriptor(
                id: setting.id,
                wireName: setting.wireName,
                label: setting.label,
                category: setting.category,
                choices: choices,
                defaultValue: setting.defaultValue
            )
        }
    }

    private static func hpLabel(_ value: String, fallback: String) -> String {
        switch value.lowercased() {
        case "auto", "autoselect", "auto-select": "Printer auto-select"
        case "tray-1", "tray1": "Tray 1"
        case "tray-2", "tray2": "Tray 2"
        case "manual", "manual-feed": "Manual feed"
        case "cardstock", "card-stock": "Cardstock / heavy"
        case "stationery": "Plain paper"
        default: fallback
        }
    }
}

public struct PrinterAdapterRegistry: Sendable {
    private let adapters: [any PrinterSettingAdapter]

    public init(adapters: [any PrinterSettingAdapter]) {
        self.adapters = adapters.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.id.rawValue < $1.id.rawValue
        }
    }

    public static let standard = Self(
        adapters: [HPPrinterAdapter(), GenericAirPrintAdapter()]
    )

    public func adapter(
        for capabilities: RawPrinterCapabilities
    ) -> any PrinterSettingAdapter {
        adapters.first { $0.matches(capabilities) } ?? GenericAirPrintAdapter()
    }

    public func settings(
        for capabilities: RawPrinterCapabilities
    ) -> [PrinterSettingDescriptor] {
        adapter(for: capabilities).settings(for: capabilities)
    }
}
