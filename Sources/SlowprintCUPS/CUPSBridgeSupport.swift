import CCUPSBridge
import Darwin
import Foundation

enum CUPSBridgeSupport {
    static var runtimeVersion: String {
        String(cString: sp_cups_runtime_version())
    }

    static func bridgeError(_ pointer: UnsafeMutablePointer<CChar>?) -> CUPSError {
        guard let pointer else {
            return .operation("CUPS operation failed without an error message.")
        }
        return .operation(String(cString: pointer))
    }

    static func string(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        let value = String(cString: pointer)
        return value.isEmpty ? nil : value
    }
}

final class OwnedCStringArray {
    private let allocated: [UnsafeMutablePointer<CChar>?]
    let pointers: [UnsafePointer<CChar>?]

    init(_ values: [String]) {
        allocated = values.map { strdup($0) }
        pointers = allocated.map { pointer in
            pointer.map { UnsafePointer<CChar>($0) }
        }
    }

    deinit {
        for pointer in allocated {
            free(pointer)
        }
    }
}
