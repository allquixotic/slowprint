import Foundation
import Testing
@testable import SlowprintAgentControl

@Suite("XPC request deadlines")
struct XPCRequestDeadlineTests {
    @Test
    func firesWhenTheAgentNeverReplies() async throws {
        let state = LockedFlag()
        let deadline = XPCRequestDeadline(timeout: .milliseconds(10)) {
            state.set()
        }

        try await Task.sleep(for: .milliseconds(30))

        #expect(state.value)
        _ = deadline
    }

    @Test
    func cancellationPreventsLateTimeout() async throws {
        let state = LockedFlag()
        let deadline = XPCRequestDeadline(timeout: .milliseconds(20)) {
            state.set()
        }
        deadline.cancel()

        try await Task.sleep(for: .milliseconds(40))

        #expect(!state.value)
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = false

    var value: Bool {
        lock.withLock { storage }
    }

    func set() {
        lock.withLock {
            storage = true
        }
    }
}
