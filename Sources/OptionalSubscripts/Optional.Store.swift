//
// github.com/screensailor 2021
//

public extension Optional where Wrapped == Any {
    
    actor Store {
        
        public typealias Value = (any Sendable)?
        public typealias BatchUpdates = [(Route, Value)]
        public typealias TransactionLevel = UInt
        
        public private(set) var data: Any?
        
        public private(set) var transactionLevel: TransactionLevel = 0
        public private(set) var transactionUpdates: [TransactionLevel: BatchUpdates] = [:]
        
        typealias ID = UInt
        typealias Subject = [ID: @Sendable (Value) -> ()]
        
        var count: UInt = 0
        var subscriptions = Tree<Location, Subject>()
        
        public init(_ data: Value = nil) {
            self.data = data
        }
    }
}

public extension Optional.Store where Wrapped == Any {
    
    typealias BufferingPolicy = AsyncStream<Value>.Continuation.BufferingPolicy
    
    @inlinable func stream(_ route: Location..., bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> AsyncStream<Value> {
        stream(route, bufferingPolicy: bufferingPolicy)
    }
    
    func stream<Route>(_ route: Route, bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> AsyncStream<Value> where Route: Collection, Route.Index == Int, Route.Element == Location {
        AsyncStream(bufferingPolicy: bufferingPolicy) { continuation in
            self.insert(continuation, for: route) { $0 }
        }
    }
}

public extension Optional.Store where Wrapped == Any {
    
    /// The value at the route as a `T`, then each change to it. Yields nil where there is no value, or it is not a `T`.
    @inlinable func stream<T>(_ route: Location..., as type: T.Type, bufferingPolicy: AsyncStream<T?>.Continuation.BufferingPolicy = .bufferingNewest(1)) -> AsyncStream<T?> where T: Sendable {
        stream(route, as: T.self, bufferingPolicy: bufferingPolicy)
    }
    
    /// The value at the route as a `T`, then each change to it. Yields nil where there is no value, or it is not a `T`.
    func stream<T, Route>(_ route: Route, as type: T.Type, bufferingPolicy: AsyncStream<T?>.Continuation.BufferingPolicy = .bufferingNewest(1)) -> AsyncStream<T?> where T: Sendable, Route: Collection, Route.Index == Int, Route.Element == Location {
        AsyncStream(bufferingPolicy: bufferingPolicy) { continuation in
            self.insert(continuation, for: route) { $0 as? T }
        }
    }
}

private extension Optional.Store where Wrapped == Any {
    
    func insert<T, Route>(_ continuation: AsyncStream<T>.Continuation, for route: Route, as typed: @escaping @Sendable (Value) -> T) where T: Sendable, Route: Collection, Route.Index == Int, Route.Element == Location {
        let route = Array(route)
        continuation.yield(typed(data[route].uncheckedSendable))
        let id = count + 1
        count = id
        subscriptions[route, inserting: Subject()][id] = { continuation.yield(typed($0)) }
        continuation.onTermination = { @Sendable [weak self] termination in
            guard let self = self else { return }
            Task {
                await self.remove(continuation: id, for: route)
            }
        }
    }
    
    func remove<Route>(continuation id: ID, for route: Route) where Route: Collection, Route.Index == Int, Route.Element == Location {
        subscriptions[route]?[id] = nil
        if subscriptions[route]?.isEmpty == true {
            subscriptions[route] = Subject?.none
        }
    }
}

public extension Optional.Store where Wrapped == Any {
    
    var isInTransaction: Bool {
        transactionLevel > 0
    }
    
    func transaction(_ updates: (Optional<Any>.Store) async throws -> ()) async rethrows {
        transactionLevel += 1
        do {
            try await updates(self)
            let levelUpdates = transactionUpdates.removeValue(forKey: transactionLevel) ?? []
            transactionLevel -= 1
            if transactionLevel > 0 {
                transactionUpdates[transactionLevel, default: []].append(contentsOf: levelUpdates)
            } else {
                batch(levelUpdates)
            }
        }
        catch {
            transactionUpdates.removeValue(forKey: transactionLevel)
            transactionLevel -= 1
            throw error
        }
    }
    
    func batch(_ updates: BatchUpdates) {
        guard transactionLevel == 0 else {
            return transactionUpdates[transactionLevel, default: []].append(contentsOf: updates)
        }
        var routes: Set<Route> = []
        for (route, value) in updates {
            data[route] = value
            routes.formUnion(
                subscriptions
                    .routes(affectedByChanging: route)
                    .filter{ subscriptions[$0]?.value != nil }
            )
        }
        for route in routes.sorted(by: <) {
            guard let subject: Subject = subscriptions[route] else { continue }
            let value = data[route].uncheckedSendable
            subject.values.forEach { $0(value) }
        }
    }
}

public extension Optional.Store where Wrapped == Any {
    
    @inlinable func set(_ route: Location..., to value: Value) {
        set(route, to: value)
    }
    
    func set<Route>(_ route: Route, to value: Value) where Route: Collection, Route.Index == Int, Route.Element == Location {
        guard transactionLevel == 0 else {
            return transactionUpdates[transactionLevel, default: []].append((Array(route), value))
        }
        data[route] = value
        didSet(route, to: value)
    }
}

extension Optional.Store where Wrapped == Any {
    
    func didSet<Route>(_ route: Route, to value: Value) where Route: Collection, Route.Index == Int, Route.Element == Location {
        for route in route.lineage.reversed() {
            guard let subject: Subject = subscriptions[route] else {
                continue
            }
            let data = data[route].uncheckedSendable
            subject.values.forEach { $0(data) }
        }
        subscriptions[route]?.traverse { subroute, subject in
            guard let subject = subject else {
                return
            }
            let data = (value as Any?)[subroute].uncheckedSendable
            subject.values.forEach { $0(data) }
        }
    }
}

public extension Optional.Store where Wrapped == Any {
    
    typealias Route = Optional<Any>.Route
    typealias Location = Optional<Any>.Location
    typealias KeyPath = Optional<Any>.KeyPath
    
    @inlinable subscript<A>(_ route: Location..., as type: A.Type = A.self) -> A {
        get throws {
            try get(route)
        }
    }
    
    @inlinable subscript<A, Route>(_ route: Route, as a: A.Type = A.self) -> A where Route: Collection, Route.Index == Int, Route.Element == Location {
        get throws {
            try get(route)
        }
    }
    
    @inlinable func get<A>(_ route: Location..., as type: A.Type = A.self) throws -> A {
        try get(route)
    }
    
    func get<A, Route>(_ route: Route, as a: A.Type = A.self) throws -> A where Route: Collection, Route.Index == Int, Route.Element == Location {
        guard let any = data[route] else {
            throw Error.nilAt(route: Array(route))
        }
        guard let a = try? Optional(any).cast(to: A.self) else {
            throw Error.casting(route: Array(route), from: type(of: any), to: A.self)
        }
        return a
    }
}

#if canImport(Foundation)
import Foundation

public extension Optional.Store where Wrapped == Any {
    
    /// The value at the route as a `T`, then each change to it. A value that is not a `T` but has the shape of one is
    /// decoded. Yields nil where there is no value, or it is neither.
    @inlinable func stream<T>(_ route: Location..., as type: T.Type, bufferingPolicy: AsyncStream<T?>.Continuation.BufferingPolicy = .bufferingNewest(1)) -> AsyncStream<T?> where T: Decodable & Sendable {
        stream(route, as: T.self, bufferingPolicy: bufferingPolicy)
    }
    
    /// The value at the route as a `T`, then each change to it. A value that is not a `T` but has the shape of one is
    /// decoded. Yields nil where there is no value, or it is neither.
    func stream<T, Route>(_ route: Route, as type: T.Type, bufferingPolicy: AsyncStream<T?>.Continuation.BufferingPolicy = .bufferingNewest(1)) -> AsyncStream<T?> where T: Decodable & Sendable, Route: Collection, Route.Index == Int, Route.Element == Location {
        AsyncStream(bufferingPolicy: bufferingPolicy) { continuation in
            self.insert(continuation, for: route) { ($0 as Any?).decoded(as: T.self) }
        }
    }
    
    /// The value at the route as a `T`, decoded if it is not a `T` but has the shape of one.
    @inlinable func get<T>(_ route: Location..., as type: T.Type = T.self) throws -> T where T: Decodable {
        try get(route)
    }
    
    /// The value at the route as a `T`, decoded if it is not a `T` but has the shape of one.
    func get<T, Route>(_ route: Route, as type: T.Type = T.self) throws -> T where T: Decodable, Route: Collection, Route.Index == Int, Route.Element == Location {
        guard let any = data[route] else {
            throw Error.nilAt(route: Array(route))
        }
        guard let value = Optional(any).decoded(as: T.self) else {
            throw Error.casting(route: Array(route), from: Swift.type(of: any), to: T.self)
        }
        return value
    }
}

extension Optional where Wrapped == Any {
    
    /// This value as a `T`, by casting where it is one and by decoding where it has the shape of one.
    func decoded<T>(as type: T.Type = T.self) -> T? where T: Decodable {
        if let value = self as? T {
            return value
        }
        guard
            let self,
            JSONSerialization.isValidJSONObject([self]),
            let json = try? JSONSerialization.data(withJSONObject: [self])
        else {
            return nil
        }
        return try? JSONDecoder().decode([T].self, from: json).first
    }
}
#endif

public extension Optional.Store where Wrapped == Any {
    
    enum Error: Swift.Error {
        case nilAt(route: Route)
        case casting(route: Route, from: Any.Type, to: Any.Type)
    }
}

extension Optional where Wrapped == Any {
    
    /// The same value as `(any Sendable)?`. The caller guarantees that it was `Sendable` when it was stored.
    var uncheckedSendable: (any Sendable)? {
        // Unchecked because Swift has no dynamic cast to a marker protocol. `Sendable` has no witness table,
        // so `Any?` and `(any Sendable)?` share one layout. Every value in a `Store` entered through an
        // `(any Sendable)?` parameter, which is what makes handing it back as one sound.
        unsafeBitCast(self, to: (any Sendable)?.self)
    }
}
