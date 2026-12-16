//
// github.com/screensailor 2021
//

#if canImport(Combine)

import Combine
import Foundation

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

    final class Subscription: Combine.Subscription, @unchecked Sendable {
        
        // Unchecked because a Combine subscriber is not `Sendable`. `lock` guards every stored property,
        // and only the one iterating task calls the subscriber, which is the serial delivery Combine requires.
        private let lock = NSLock()
        private var sequence: Sequence?
        private var subscriber: Subscriber?
        
        typealias Subscriber = AnySubscriber<Output, Failure>
        private var demand: Subscribers.Demand = .none
        private var task: Task<(), Never>?

        init(subscriber: Subscriber, sequence: Sequence) {
            self.sequence = sequence
            self.subscriber = subscriber
        }

        func request(_ more: Subscribers.Demand) {
            lock.withLock {
                demand += more
                guard
                    demand > 0,
                    task == nil,
                    let sequence
                else {
                    return
                }
                task = Task { await self.deliver(sequence) }
            }
        }
        
        func cancel() {
            lock.withLock {
                sequence = nil
                subscriber = nil
                task?.cancel()
                task = nil
            }
        }

        private func deliver(_ sequence: Sequence) async {
            var iterator = sequence.makeAsyncIterator()
            while let subscriber = subscriberWithDemand() {
                guard let element = try? await iterator.next() else {
                    finish()?.receive(completion: .finished) // TODO: errors
                    return
                }
                guard !Task.isCancelled else {
                    return
                }
                let more = subscriber.receive(element)
                lock.withLock { demand += more }
                await Task.yield()
            }
        }
        
        /// The subscriber, having taken one from its demand, or nil when there is no demand or no subscriber.
        private func subscriberWithDemand() -> Subscriber? {
            lock.withLock {
                guard
                    let subscriber,
                    demand > 0
                else {
                    task = nil
                    return nil
                }
                demand -= 1
                return subscriber
            }
        }
        
        private func finish() -> Subscriber? {
            lock.withLock {
                defer { subscriber = nil }
                sequence = nil
                task = nil
                return subscriber
            }
        }
    }
    
    public init(_ sequence: Sequence) {
        self.sequence = sequence
    }
    
    public func receive<S>(subscriber: S) where S : Subscriber, Never == S.Failure, Output == S.Input {
        subscriber.receive(subscription: Subscription(subscriber: AnySubscriber(subscriber), sequence: sequence))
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
