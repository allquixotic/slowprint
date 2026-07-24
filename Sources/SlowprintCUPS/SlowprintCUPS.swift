import CCUPSBridge

public enum SlowprintCUPSModule: Sendable {
    public static var runtimeVersion: String {
        String(cString: sp_cups_runtime_version())
    }
}
