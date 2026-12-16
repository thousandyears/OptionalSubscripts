//
// github.com/screensailor 2021
//

#if canImport(Combine)

import Combine
import Synchronization

public extension Optional.Pond where Wrapped == Any {
    
    @inlinable func publisher(for route: Location..., bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> sending AnyPublisher<Any?, Never> {
        stream(route, bufferingPolicy: bufferingPolicy).publisher().map{ $0 as Any? }.eraseToAnyPublisher()
    }
    
    @inlinable func publisher<Route>(for route: Route, bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> sending AnyPublisher<Any?, Never> where Route: Collection, Route.Index == Int, Route.Element == Location {
        stream(route, bufferingPolicy: bufferingPolicy).publisher().map{ $0 as Any? }.eraseToAnyPublisher()
    }
}

public extension Optional.Store where Wrapped == Any {
    
    @inlinable func publisher(for route: Location..., bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> sending AnyPublisher<Any?, Never> {
        stream(route, bufferingPolicy: bufferingPolicy).publisher().map{ $0 as Any? }.eraseToAnyPublisher()
    }
    
    @inlinable func publisher<Route>(for route: Route, bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> sending AnyPublisher<Any?, Never> where Route: Collection, Route.Index == Int, Route.Element == Location {
        stream(route, bufferingPolicy: bufferingPolicy).publisher().map{ $0 as Any? }.eraseToAnyPublisher()
    }
}

public extension Dictionary.Store {
    
    @inlinable func publisher(for key: Key, bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> sending AnyPublisher<Value?, Never> {
        stream(key, bufferingPolicy: bufferingPolicy).publisher().eraseToAnyPublisher()
    }
}

public extension AsyncSequence {
    
    func publisher() -> AsyncSequencePublisher<Self> where Self: Sendable, Element: Sendable {
        .init(self)
    }
}

public struct AsyncSequencePublisher<Sequence>: Publisher where Sequence: AsyncSequence & Sendable, Sequence.Element: Sendable {
    
    public typealias Output = Sequence.Element
    public typealias Failure = Never
    
    private let sequence: Sequence

    final class Subscription: Combine.Subscription, Sendable {
        
        typealias Subscriber = AnySubscriber<Output, Failure>
        
        private struct State {
            var demand: Subscribers.Demand = .none
            var isFinished = false
            var task: Task<(), Never>?
        }
        
        private let state = Mutex(State())
        private let demandArrived: AsyncStream<()>.Continuation

        /// One task holds the subscriber for the life of the subscription and is its only caller,
        /// which is the serial delivery Combine requires.
        init(subscriber: sending Subscriber, sequence: Sequence) {
            let (demands, demandArrived) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
            self.demandArrived = demandArrived
            let task = Task {
                await self.deliver(sequence, to: subscriber, on: demands)
            }
            state.withLock { $0.task = task }
        }

        func request(_ more: Subscribers.Demand) {
            state.withLock { $0.demand += more }
            demandArrived.yield()
        }
        
        func cancel() {
            _ = finish()
        }

        private func deliver(_ sequence: Sequence, to subscriber: Subscriber, on demands: AsyncStream<()>) async {
            var iterator = sequence.makeAsyncIterator()
            for await _ in demands {
                while takeDemand() {
                    guard let element = try? await iterator.next() else {
                        if finish() {
                            subscriber.receive(completion: .finished) // TODO: errors
                        }
                        return
                    }
                    guard !isFinished else {
                        return
                    }
                    let more = subscriber.receive(element)
                    state.withLock { $0.demand += more }
                    await Task.yield()
                }
            }
        }
        
        /// Whether there was demand to take one from. False once the subscription has finished.
        private func takeDemand() -> Bool {
            state.withLock { state in
                guard
                    !state.isFinished,
                    state.demand > 0
                else {
                    return false
                }
                state.demand -= 1
                return true
            }
        }
        
        private var isFinished: Bool {
            state.withLock { $0.isFinished }
        }
        
        /// Whether this call finished the subscription. False when it had finished already.
        private func finish() -> Bool {
            let task: Task<(), Never>? = state.withLock { state in
                guard !state.isFinished else {
                    return nil
                }
                state.isFinished = true
                defer { state.task = nil }
                return state.task
            }
            task?.cancel()
            demandArrived.finish()
            return task != nil
        }
    }
    
    public init(_ sequence: Sequence) {
        self.sequence = sequence
    }
    
    public func receive<S>(subscriber: S) where S : Subscriber, Never == S.Failure, Output == S.Input {
        // Unsafe because Combine hands over a subscriber that is not `Sendable` and expects it to be called
        // from wherever its values arise. Combine's rule that a subscriber is called serially is what makes
        // that sound: this function calls it once, here, and after that only the subscription's task does.
        nonisolated(unsafe) let delivered = AnySubscriber(subscriber)
        subscriber.receive(subscription: Subscription(subscriber: delivered, sequence: sequence))
    }
}

public extension Publisher {
    
    @inlinable func filter<A>(_: A.Type = A.self) -> Publishers.CompactMap<Self, A> {
        compactMap{ $0 as? A }
    }
    
    @inlinable func cast<A>(to: A.Type = A.self) -> Publishers.TryMap<Self, A> {
        tryMap { o in
            guard let a = o as? A else {
                throw CastingError(describing: o, to: A.self)
            }
            return a
        }
    }
}
#endif
