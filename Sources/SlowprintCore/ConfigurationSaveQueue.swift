import Foundation

/// Serializes whole-configuration snapshots without blocking the main thread.
///
/// UI controls can enqueue a snapshot synchronously, which makes their
/// observable state update immediately. Each background save awaits its
/// predecessor so an older, slower write can never overwrite a newer edit.
@MainActor
public final class ConfigurationSaveQueue {
    private let store: any ConfigurationPersisting
    private var tail: Task<Void, any Error>?

    public init(store: any ConfigurationPersisting) {
        self.store = store
    }

    @discardableResult
    public func enqueue(
        _ configuration: SlowprintConfiguration
    ) -> Task<Void, any Error> {
        let previous = tail
        let store = store
        let task = Task {
            if let previous {
                // A failed older snapshot must not prevent a newer snapshot
                // from reaching disk.
                _ = try? await previous.value
            }
            try await store.save(configuration)
        }
        tail = task
        return task
    }

    public func flush() async throws {
        try await tail?.value
    }
}
