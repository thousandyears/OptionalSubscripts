//
// github.com/screensailor 2021
//

import Synchronization

/// What a subscriber was sent, by the task that delivers to it.
private final class Received: Sendable {
    
    private struct State {
        var elements: [Int] = []
        var isComplete = false
    }
    
    private let state = Mutex(State())
    
    var elements: [Int] {
        state.withLock{ $0.elements }
    }
    
    var isComplete: Bool {
        state.withLock{ $0.isComplete }
    }
    
    /// The subscription to the publisher, which delivers only what the caller then requests of it.
    func subscription<P>(to publisher: P) -> any Subscription where P: Publisher, P.Output == Int, P.Failure == Never {
        var subscription: (any Subscription)?
        publisher.subscribe(AnySubscriber(
            receiveSubscription: { subscription = $0 },
            receiveValue: { element in
                self.state.withLock{ $0.elements.append(element) }
                return .none
            },
            receiveCompletion: { _ in
                self.state.withLock{ $0.isComplete = true }
            }
        ))
        return subscription!
    }
}

/// Counts from 1 to 3, from 1 again for each iterator made of it.
private struct Count: AsyncSequence, Sendable {
    
    struct AsyncIterator: AsyncIteratorProtocol {
        
        var last = 0
        
        mutating func next() async -> Int? {
            guard last < 3 else {
                return nil
            }
            last += 1
            return last
        }
    }
    
    func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator()
    }
}

final class Combine™: Hopes {
    
    func test_demand_in_parts_carries_on_through_the_sequence() async throws {
        
        let received = Received()
        let subscription = received.subscription(to: Count().publisher())
        
        subscription.request(.max(1))
        let first = await eventually { received.elements == [1] }
        hope.true(first)
        
        subscription.request(.max(1))
        let second = await eventually { received.elements == [1, 2] }
        hope.true(second)
        
        subscription.request(.max(2))
        let complete = await eventually { received.isComplete }
        hope.true(complete)
        hope(received.elements) == [1, 2, 3]
    }
    
    func test_no_delivery_after_cancel() async throws {
        
        let (stream, continuation) = AsyncStream.makeStream(of: Int.self)
        let received = Received()
        let subscription = received.subscription(to: stream.publisher())
        
        subscription.request(.unlimited)
        continuation.yield(1)
        
        let first = await eventually { received.elements == [1] }
        hope.true(first)
        
        subscription.cancel()
        continuation.yield(2)
        continuation.yield(3)
        continuation.finish()
        
        try await Task.sleep(seconds: 0.1)
        hope(received.elements) == [1]
        hope(received.isComplete) == false
    }
    
    func test_delivers_no_more_than_was_asked_for() async throws {
        
        let (stream, continuation) = AsyncStream.makeStream(of: Int.self)
        let received = Received()
        let subscription = received.subscription(to: stream.publisher())
        
        continuation.yield(1)
        continuation.yield(2)
        continuation.yield(3)
        
        try await Task.sleep(seconds: 0.05)
        hope(received.elements) == []
        
        subscription.request(.max(1))
        let first = await eventually { received.elements == [1] }
        hope.true(first)
        
        try await Task.sleep(seconds: 0.05)
        hope(received.elements) == [1]
        
        subscription.request(.max(2))
        let rest = await eventually { received.elements == [1, 2, 3] }
        hope.true(rest)
        hope(received.isComplete) == false
    }
    
    func test_completes_when_the_sequence_ends() async throws {
        
        let (stream, continuation) = AsyncStream.makeStream(of: Int.self)
        let received = Received()
        let subscription = received.subscription(to: stream.publisher())
        
        subscription.request(.unlimited)
        continuation.yield(1)
        continuation.finish()
        
        let complete = await eventually { received.isComplete }
        hope.true(complete)
        hope(received.elements) == [1]
    }
}
