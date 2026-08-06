import CCUPS
import Foundation

struct BridgePrinter: Sendable {
    let identifier: String
    let name: String
    let displayName: String?
    let uri: String?
    let makeAndModel: String?
    let isDefault: Bool
}

struct BridgeCapability: Sendable {
    let name: String
    let values: [String]
    let labels: [String: String]
    let defaultValue: String?
}

struct BridgeMedia: Sendable {
    let ppdName: String
    let displayName: String
    let widthHundredthsMM: Int32
    let lengthHundredthsMM: Int32
    let bottomHundredthsMM: Int32
    let leftHundredthsMM: Int32
    let rightHundredthsMM: Int32
    let topHundredthsMM: Int32
    let isDefault: Bool
}

/// Swift replacement for the former C bridge over system libcups.
///
/// Every libcups object is owned and released inside the call that created it:
/// destination arrays, destination info, HTTP connections, IPP requests and
/// responses, CUPS option lists, and job arrays never escape a bridge function.
/// Raw pointers stay confined to the enclosing `with*` scope.
enum CUPSBridge {
    static var runtimeVersion: String {
        "\(CUPS_VERSION_MAJOR).\(CUPS_VERSION_MINOR).\(CUPS_VERSION_PATCH)"
    }

    // MARK: - Printers

    static func copyPrinters() throws -> [BridgePrinter] {
        try withDestinations { count, destinations in
            guard let destinations, count > 0 else { return [] }
            var printers: [BridgePrinter] = []
            printers.reserveCapacity(Int(count))
            for index in 0 ..< Int(count) {
                let destination = destinations.advanced(by: index)
                guard let name = string(destination.pointee.name) else { continue }
                let instance = string(destination.pointee.instance)
                printers.append(
                    BridgePrinter(
                        identifier: instance.map { "\(name)/\($0)" } ?? name,
                        name: name,
                        displayName: option("printer-info", in: destination),
                        uri: option("device-uri", in: destination),
                        makeAndModel: option("printer-make-and-model", in: destination),
                        isDefault: destination.pointee.is_default != 0
                    )
                )
            }
            return printers
        }
    }

    // MARK: - Capabilities

    static func copyCapabilities(
        printerIdentifier: String,
        optionNames: [String]
    ) throws -> [BridgeCapability] {
        try withDestinationInfo(printerIdentifier: printerIdentifier) { destination, http, info in
            optionNames.map { optionName in
                capability(
                    named: optionName,
                    destination: destination,
                    http: http,
                    info: info
                )
            }
        }
    }

    private static func capability(
        named optionName: String,
        destination: UnsafeMutablePointer<cups_dest_t>,
        http: OpaquePointer,
        info: OpaquePointer
    ) -> BridgeCapability {
        var values: [String] = []
        var labels: [String: String] = [:]
        let supported = cupsFindDestSupported(http, destination, info, optionName)
        let valueCount = supported == nil ? 0 : ippGetCount(supported)
        for valueIndex in 0 ..< valueCount {
            guard let value = ippValueString(supported, valueIndex), !value.isEmpty else {
                continue
            }
            values.append(value)
            // The localized pointer is owned by the destination info; copy now.
            let localized = cupsLocalizeDestValue(http, destination, info, optionName, value)
                .flatMap(string)
            labels[value] = localized ?? value
        }

        let defaultAttribute = cupsFindDestDefault(http, destination, info, optionName)
        let defaultValue = ippValueString(defaultAttribute, 0)
            ?? option(optionName, in: destination)
        return BridgeCapability(
            name: optionName,
            values: values,
            labels: labels,
            defaultValue: defaultValue
        )
    }

    // MARK: - Media

    static func copyMedia(printerIdentifier: String) throws -> [BridgeMedia] {
        try withDestinationInfo(printerIdentifier: printerIdentifier) { destination, http, info in
            let flags = UInt32(CUPS_MEDIA_FLAGS_DEFAULT)
            let mediaCount = cupsGetDestMediaCount(http, destination, info, flags)
            guard mediaCount > 0 else {
                throw CUPSError.operation("Printer reports no supported media geometry.")
            }

            var defaultSize = cups_size_t()
            let hasDefault = cupsGetDestMediaDefault(
                http,
                destination,
                info,
                flags,
                &defaultSize
            ) != 0
            let defaultKeyword = fixedCString(defaultSize.media)

            var media: [BridgeMedia] = []
            media.reserveCapacity(Int(mediaCount))
            for index in 0 ..< mediaCount {
                var size = cups_size_t()
                guard cupsGetDestMediaByIndex(http, destination, info, index, flags, &size) != 0
                else {
                    throw lastCUPSError()
                }
                let pwgKeyword = fixedCString(size.media)
                var known = pwgMediaForPWG(pwgKeyword)
                if known == nil {
                    known = pwgMediaForSize(size.width, size.length)
                }
                let ppdName = known.flatMap { string($0.pointee.ppd) }
                let localized = cupsLocalizeDestMedia(http, destination, info, flags, &size)
                    .flatMap(string)
                media.append(
                    BridgeMedia(
                        ppdName: ppdName ?? pwgKeyword,
                        displayName: localized ?? ppdName ?? pwgKeyword,
                        widthHundredthsMM: size.width,
                        lengthHundredthsMM: size.length,
                        bottomHundredthsMM: size.bottom,
                        leftHundredthsMM: size.left,
                        rightHundredthsMM: size.right,
                        topHundredthsMM: size.top,
                        isDefault: hasDefault && pwgKeyword == defaultKeyword
                    )
                )
            }
            return media
        }
    }

    // MARK: - Job submission and lifecycle

    static func submitPDF(
        printerIdentifier: String,
        title: String,
        pdf: Data,
        options: [(name: String, value: String)]
    ) throws -> Int32 {
        guard !pdf.isEmpty else {
            throw CUPSError.operation("PDF submission arguments are invalid.")
        }
        return try withDestinationInfo(printerIdentifier: printerIdentifier) { destination, http, info in
            var cupsOptions: UnsafeMutablePointer<cups_option_t>?
            var cupsOptionCount: Int32 = 0
            for option in options {
                cupsOptionCount = cupsAddOption(
                    option.name,
                    option.value,
                    cupsOptionCount,
                    &cupsOptions
                )
            }
            defer { cupsFreeOptions(cupsOptionCount, cupsOptions) }

            var jobID: Int32 = 0
            let createStatus = cupsCreateDestJob(
                http,
                destination,
                info,
                &jobID,
                title,
                cupsOptionCount,
                cupsOptions
            )
            guard createStatus.rawValue <= IPP_STATUS_OK_EVENTS_COMPLETE.rawValue else {
                throw lastCUPSError()
            }

            do {
                let startStatus = cupsStartDestDocument(
                    http,
                    destination,
                    info,
                    jobID,
                    title,
                    CUPS_FORMAT_PDF,
                    0,
                    nil,
                    1
                )
                guard startStatus == HTTP_STATUS_CONTINUE else {
                    throw lastCUPSError()
                }
                try pdf.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    guard let base = raw.baseAddress else {
                        throw CUPSError.operation("Child PDF is empty.")
                    }
                    var offset = 0
                    while offset < raw.count {
                        let chunk = min(1 << 20, raw.count - offset)
                        let writeStatus = cupsWriteRequestData(
                            http,
                            base.advanced(by: offset).assumingMemoryBound(to: CChar.self),
                            chunk
                        )
                        guard writeStatus == HTTP_STATUS_CONTINUE else {
                            throw lastCUPSError()
                        }
                        offset += chunk
                    }
                }
            } catch {
                // A created but unfinished job would otherwise linger in the queue.
                cupsCancelDestJob(http, destination, jobID)
                throw error
            }

            let finishStatus = cupsFinishDestDocument(http, destination, info)
            guard finishStatus.rawValue <= IPP_STATUS_OK_EVENTS_COMPLETE.rawValue else {
                throw lastCUPSError()
            }
            return jobID
        }
    }

    static func jobState(printerIdentifier: String, jobID: Int32) throws -> Int {
        try withDestinations { count, destinations in
            guard let destination = findDestination(
                identifier: printerIdentifier,
                count: count,
                destinations: destinations
            ) else {
                throw CUPSError.operation("Printer destination was not found.")
            }

            var jobs: UnsafeMutablePointer<cups_job_t>?
            let jobCount = cupsGetJobs(
                &jobs,
                destination.pointee.name,
                0,
                CUPS_WHICHJOBS_ALL
            )
            guard jobCount >= 0 else { throw lastCUPSError() }
            defer { cupsFreeJobs(jobCount, jobs) }

            // A job CUPS no longer reports has left the queue; treat as completed.
            var state = IPP_JSTATE_COMPLETED
            if let jobs {
                for index in 0 ..< Int(jobCount) where jobs[index].id == jobID {
                    state = jobs[index].state
                    break
                }
            }
            return Int(state.rawValue)
        }
    }

    static func cancelJob(printerIdentifier: String, jobID: Int32) throws {
        try withConnectedDestination(printerIdentifier: printerIdentifier) { destination, http in
            let status = cupsCancelDestJob(http, destination, jobID)
            guard status.rawValue <= IPP_STATUS_OK_EVENTS_COMPLETE.rawValue else {
                throw lastCUPSError()
            }
        }
    }

    // MARK: - Local queue administration

    static func ensureLocalPrinter(
        name printerName: String,
        deviceURI: String,
        descriptorPath: String
    ) throws {
        guard !printerName.isEmpty, !deviceURI.isEmpty, !descriptorPath.isEmpty else {
            throw CUPSError.operation(
                "Printer name, device URI, and queue descriptor are required."
            )
        }

        // Never overwrite an unrelated queue that happens to use our fixed name.
        // A prior slowprint release can be upgraded in place from its temporary
        // discovered destination or old listener address.
        if let existing = cupsGetNamedDest(nil, printerName, nil) {
            defer { cupsFreeDests(1, existing) }
            let owned = containsSlowprint(option("printer-info", in: existing))
                || containsSlowprint(option("printer-make-and-model", in: existing))
                || option("device-uri", in: existing) == deviceURI
            guard owned else {
                throw CUPSError.operation(
                    "A different printer already uses the name \"\(printerName)\". "
                        + "Rename or remove it, then restart slowprint."
                )
            }
        }

        guard let request = ippNewRequest(IPP_OP_CUPS_ADD_MODIFY_PRINTER) else {
            throw CUPSError.operation("Could not allocate the CUPS registration request.")
        }
        addAdministrationTargets(to: request, printerName: printerName)
        ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_URI, "device-uri", nil, deviceURI)
        ippAddString(request, IPP_TAG_PRINTER, IPP_TAG_TEXT, "printer-info", nil, "slowprint")
        ippAddString(
            request,
            IPP_TAG_PRINTER,
            IPP_TAG_TEXT,
            "printer-location",
            nil,
            "This Mac"
        )
        ippAddBoolean(request, IPP_TAG_PRINTER, "printer-is-accepting-jobs", 1)
        ippAddBoolean(request, IPP_TAG_PRINTER, "printer-is-shared", 0)
        ippAddInteger(
            request,
            IPP_TAG_PRINTER,
            IPP_TAG_ENUM,
            "printer-state",
            Int32(IPP_PSTATE_IDLE.rawValue)
        )

        // cupsDoFileRequest consumes the request, including failure paths.
        guard let response = cupsDoFileRequest(nil, request, "/admin/", descriptorPath) else {
            throw lastCUPSError()
        }
        defer { ippDelete(response) }

        let status = ippGetStatusCode(response)
        if status.rawValue >= IPP_STATUS_ERROR_BAD_REQUEST.rawValue {
            let attribute = ippFindAttribute(response, "status-message", IPP_TAG_TEXT)
            let message = ippGetString(attribute, 0, nil).flatMap(string)
                ?? ippErrorString(status).flatMap(string)
            throw CUPSError.operation(message ?? "Unknown CUPS error.")
        }
    }

    static func removeOwnedLocalPrinter(name printerName: String) throws {
        guard !printerName.isEmpty else {
            throw CUPSError.operation("Printer name is required.")
        }

        let existingQueue: Bool = try withDestinations { count, destinations in
            guard let existing = cupsGetDest(printerName, nil, count, destinations) else {
                return false
            }
            let owned = containsSlowprint(option("printer-info", in: existing))
                || containsSlowprint(option("printer-make-and-model", in: existing))
                || option("device-uri", in: existing) == "ipp://127.0.0.1:8631/ipp/print"
            guard owned else {
                throw CUPSError.operation(
                    "The queue named \"slowprint\" is not owned by slowprint "
                        + "and was not removed."
                )
            }
            return true
        }
        guard existingQueue else { return }

        guard let request = ippNewRequest(IPP_OP_CUPS_DELETE_PRINTER) else {
            throw CUPSError.operation("Could not allocate the CUPS removal request.")
        }
        addAdministrationTargets(to: request, printerName: printerName)

        guard let response = cupsDoRequest(nil, request, "/admin/") else {
            throw lastCUPSError()
        }
        defer { ippDelete(response) }

        let status = ippGetStatusCode(response)
        if status.rawValue >= IPP_STATUS_ERROR_BAD_REQUEST.rawValue {
            let message = ippErrorString(status).flatMap(string)
            throw CUPSError.operation(message ?? "Unknown CUPS error.")
        }
    }

    private static func addAdministrationTargets(
        to request: OpaquePointer,
        printerName: String
    ) {
        ippAddString(
            request,
            IPP_TAG_OPERATION,
            IPP_TAG_URI,
            "printer-uri",
            nil,
            "ipp://localhost/printers/\(printerName)"
        )
        ippAddString(
            request,
            IPP_TAG_OPERATION,
            IPP_TAG_NAME,
            "requesting-user-name",
            nil,
            cupsUser()
        )
    }

    // MARK: - Scoped libcups ownership

    private static func withDestinations<T>(
        _ body: (Int32, UnsafeMutablePointer<cups_dest_t>?) throws -> T
    ) throws -> T {
        var destinations: UnsafeMutablePointer<cups_dest_t>?
        let count = cupsGetDests(&destinations)
        defer { cupsFreeDests(max(0, count), destinations) }
        guard count >= 0 else { throw lastCUPSError() }
        return try body(count, destinations)
    }

    private static func withConnectedDestination<T>(
        printerIdentifier: String,
        _ body: (UnsafeMutablePointer<cups_dest_t>, OpaquePointer) throws -> T
    ) throws -> T {
        try withDestinations { count, destinations in
            guard let destination = findDestination(
                identifier: printerIdentifier,
                count: count,
                destinations: destinations
            ) else {
                throw CUPSError.operation("Printer destination was not found.")
            }
            let http = try connect(destination)
            defer { httpClose(http) }
            return try body(destination, http)
        }
    }

    private static func withDestinationInfo<T>(
        printerIdentifier: String,
        _ body: (UnsafeMutablePointer<cups_dest_t>, OpaquePointer, OpaquePointer) throws -> T
    ) throws -> T {
        try withConnectedDestination(printerIdentifier: printerIdentifier) { destination, http in
            guard let info = cupsCopyDestInfo(http, destination) else {
                throw lastCUPSError()
            }
            defer { cupsFreeDestInfo(info) }
            return try body(destination, http, info)
        }
    }

    private static func connect(
        _ destination: UnsafeMutablePointer<cups_dest_t>
    ) throws -> OpaquePointer {
        // Connect through the scheduler so configured USB, legacy driver, shared,
        // and IPP queues all work. DEVICE would bypass the queue and only supports
        // directly reachable IPP printers.
        var resource = [CChar](repeating: 0, count: 1024)
        let http = resource.withUnsafeMutableBufferPointer { buffer in
            cupsConnectDest(
                destination,
                UInt32(CUPS_DEST_FLAGS_NONE),
                30000,
                nil,
                buffer.baseAddress,
                buffer.count,
                nil,
                nil
            )
        }
        guard let http else { throw lastCUPSError() }
        return http
    }

    private static func findDestination(
        identifier: String,
        count: Int32,
        destinations: UnsafeMutablePointer<cups_dest_t>?
    ) -> UnsafeMutablePointer<cups_dest_t>? {
        guard let slashIndex = identifier.firstIndex(of: "/") else {
            return cupsGetDest(identifier, nil, count, destinations)
        }
        let name = String(identifier[..<slashIndex])
        let instance = String(identifier[identifier.index(after: slashIndex)...])
        return cupsGetDest(name, instance, count, destinations)
    }

    // MARK: - Value conversion

    private static func ippValueString(_ attribute: OpaquePointer?, _ index: Int32) -> String? {
        guard let attribute else { return nil }
        let tag = ippGetValueTag(attribute)
        if tag == IPP_TAG_INTEGER || tag == IPP_TAG_ENUM {
            return String(ippGetInteger(attribute, index))
        }
        if tag == IPP_TAG_BOOLEAN {
            return ippGetBoolean(attribute, index) != 0 ? "true" : "false"
        }
        if tag == IPP_TAG_RANGE {
            var upper: Int32 = 0
            let lower = ippGetRange(attribute, index, &upper)
            return "\(lower)-\(upper)"
        }
        return ippGetString(attribute, index, nil).flatMap(string)
    }

    private static func option(
        _ name: String,
        in destination: UnsafeMutablePointer<cups_dest_t>
    ) -> String? {
        cupsGetOption(
            name,
            destination.pointee.num_options,
            destination.pointee.options
        ).flatMap(string)
    }

    private static func string(_ pointer: UnsafePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        let value = String(cString: pointer)
        return value.isEmpty ? nil : value
    }

    private static func string(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
        string(UnsafePointer(pointer))
    }

    /// Decodes a fixed-size C `char` array field (imported as a tuple) up to NUL.
    private static func fixedCString<T>(_ field: T) -> String {
        withUnsafeBytes(of: field) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func containsSlowprint(_ value: String?) -> Bool {
        value?.range(of: "slowprint", options: .caseInsensitive) != nil
    }

    private static func lastCUPSError() -> CUPSError {
        guard let message = cupsLastErrorString() else {
            return .operation("Unknown CUPS error.")
        }
        return .operation(String(cString: message))
    }
}
