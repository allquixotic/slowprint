import Foundation
import Testing
@testable import SlowprintCore

@Suite("Ordered configuration persistence")
struct ConfigurationSaveQueueTests {
    @Test
    @MainActor
    func delayedWritesRemainOrderedAndFlushPersistsLatestValue() async throws {
        let store = DelayedConfigurationStore()
        let queue = ConfigurationSaveQueue(store: store)

        queue.enqueue(try configuration(delay: 17))
        queue.enqueue(try configuration(delay: 23))
        queue.enqueue(try configuration(delay: 91))
        try await queue.flush()

        let savedDelays = await store.savedDelays()
        #expect(savedDelays == [17, 23, 91])
        #expect(await store.load().delay.seconds == 91)
    }

    private func configuration(
        delay seconds: Double
    ) throws -> SlowprintConfiguration {
        SlowprintConfiguration(delay: try PacingDelay(seconds: seconds))
    }
}

private actor DelayedConfigurationStore: ConfigurationPersisting {
    private var configurations: [SlowprintConfiguration] = []

    func load() -> SlowprintConfiguration {
        configurations.last ?? SlowprintConfiguration()
    }

    func save(_ configuration: SlowprintConfiguration) async throws {
        // The first edit is deliberately slow. Unordered tasks would let it
        // overwrite the newer values after they had already completed.
        if configuration.delay.seconds == 17 {
            try await Task.sleep(for: .milliseconds(100))
        }
        configurations.append(configuration)
    }

    func savedDelays() -> [Double] {
        configurations.map(\.delay.seconds)
    }
}
