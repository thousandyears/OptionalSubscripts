//
// github.com/screensailor 2021
//

@globalActor actor TestActor {
	static let shared = TestActor()
}

/// Whether the condition became true within the given time. For state that settles after a task hop.
func eventually(within seconds: Double = 1, _ condition: @Sendable () async -> Bool) async -> Bool {
    let end = DispatchTime.now() + seconds
    while DispatchTime.now() < end {
        if await condition() { return true }
        try? await Task.sleep(seconds: 0.001)
    }
    return await condition()
}

extension Task where Success == Never, Failure == Never {
    
    @inlinable static func sleep(seconds duration: Double) async throws {
        try await sleep(nanoseconds: UInt64(1_000_000_000 * duration))
    }
}

extension Optional.Store where Wrapped == Any {
    
    func json(at route: Route = [], _ options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .sortedKeys, .prettyPrinted]) throws -> Data {
        try (data as Any?)[route].json(options)
    }
}
