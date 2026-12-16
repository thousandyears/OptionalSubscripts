//
// github.com/screensailor 2021
//

import Dispatch // TODO: #if canImport

public extension Optional where Wrapped == Any {
    
    actor Pond<Source> where Source: Geyser {

        public let source: Source
        public let store: Optional<Any>.Store
        
        public private(set) var cancellingGracePeriodInNanoseconds: UInt64 = 0
        public private(set) var sourceIDs: [Route: Source.GushID] = [:]
        public private(set) var gushSources: [Source.GushID: GushSource] = [:]

        public struct GushSource: Sendable {
            
            public fileprivate(set) var pendingContinuations: [PendingContinuation]?
            public fileprivate(set) var cancelTimestamp: DispatchTime?
            public fileprivate(set) var referenceCount: UInt = 0
            
            let task: Task<(), Error>
            let route: Route
            
            init(task: Task<(), Error>, route: Route, pending: PendingContinuation) {
                self.task = task
                self.route = route
                self.pendingContinuations = [pending]
            }
        }

        public struct PendingContinuation: Sendable {
            
            public let route: Route
            public let limit: BufferingPolicy
            
            let continuation: Continuation
        }
        
        public typealias Value = (any Sendable)?
        public typealias Continuation = AsyncStream<AsyncStream<Value>>.Continuation

        public init(source: Source, store: Optional<Any>.Store = .init()) {
            self.source = source
            self.store = store
        }
    }
}

public extension Optional.Pond where Wrapped == Any {
    
    func setCancellingGracePeriod(to seconds: Double) {
        cancellingGracePeriodInNanoseconds = UInt64(max(0, seconds * 1_000_000_000))
    }
}

public extension Optional.Pond where Wrapped == Any {
    
    typealias Route = Optional<Any>.Route
    typealias Location = Optional<Any>.Location
    
    typealias Stream = AsyncFlatMapSequence<AsyncStream<AsyncStream<Value>>, AsyncStream<Value>>
    typealias BufferingPolicy = AsyncStream<Value>.Continuation.BufferingPolicy

    /// The values at the route, from the source that serves it: the current value once the source has gushed, then each change.
    ///
    /// A route no source serves is a stream that finishes at once, without a value: the source's mapping for the route
    /// named no source (nil), ended, or threw, before it had named one. A subscriber can tell that from a served route
    /// with no value there, which yields nil and stays open.
    @inlinable nonisolated func stream(_ route: Location..., bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> Stream {
        stream(route, bufferingPolicy: bufferingPolicy)
    }
    
    /// The values at the route, from the source that serves it. A route no source serves is a stream that finishes at once.
    nonisolated func stream<Route>(_ route: Route, bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> Stream where Route: Collection, Route.Index == Int, Route.Element == Location {
        let route = Array(route)
        return AsyncStream { continuation in
            let task = Task {
                try await stream(route, to: continuation, limit: bufferingPolicy)
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }.flatMap{ $0 }
    }
}

private extension Optional.Pond where Wrapped == Any {
    
    /// Follows the source's mapping for the route. Finishes the continuation if the mapping names no source,
    /// ends or throws before it has named one.
    func stream(_ route: Route, to continuation: Continuation, limit: BufferingPolicy) async throws {
        
        var isServed = false
        
        defer {
            if !isServed {
                continuation.finish()
            }
        }
        
        for try await src in await source.source(of: route) {
            
            guard let src = src else {
                return
            }
            
            isServed = true
            
            connect(route, to: continuation, limit: limit, with: src.id, at: src.route)
        }
    }
    
    func connect(_ route: Route, to continuation: Continuation, limit: BufferingPolicy, with id: Source.GushID, at gushRoute: Route) {
        
        switch sourceIDs[gushRoute] {
            
        case id?:
            guard let gushSource = gushSources[id] else {
                assertionFailure("Missing gush source \(id)")
                return
            }
            if gushSource.pendingContinuations == nil {
                yield(route, to: continuation, limit: limit, with: id)
            } else {
                gushSources[id]?.pendingContinuations?.append(
                    PendingContinuation(route: route, limit: limit, continuation: continuation)
                )
            }
            
        case let other?:
            cancel(task: other) // TODO: route counting?
            fallthrough
            
        default:
            let task = Task {
                try await gush(from: id, to: gushRoute)
            }
            sourceIDs[gushRoute] = id
            gushSources[id] = GushSource(
                task: task,
                route: gushRoute,
                pending: PendingContinuation(route: route, limit: limit, continuation: continuation)
            )
        }
    }
    
    func gush(from id: Source.GushID, to gushRoute: Route) async throws {
        for try await gush in await source.stream(id) {
            await store.set(gushRoute, to: gush)
            didGush(from: id)
        }
    }
    
    func didGush(from id: Source.GushID) {
        guard let gushSource = gushSources[id] else {
            return // cancelled while this gush was on its way
        }
        if let pending = gushSource.pendingContinuations {
            gushSources[id]?.pendingContinuations = nil
            for o in pending {
                yield(o.route, to: o.continuation, limit: o.limit, with: id)
            }
        }
    }
    
    func yield(_ route: Route, to continuation: Continuation, limit: BufferingPolicy, with source: Source.GushID) {
        let stream = AsyncStream<Value>{ continuation in
            count(for: source, of: +1)
            let task = Task {
                for await o in await store.stream(route, bufferingPolicy: limit) {
                    continuation.yield(o)
                }
            }
            continuation.onTermination = { @Sendable [weak self] _ in
                task.cancel()
                Task { [weak self] in
                    await self?.count(for: source, of: -1)
                }
            }
        }
        continuation.yield(stream)
    }
    
    func count(for id: Source.GushID, of change: Int) {
        guard let o = gushSources[id] else {
            // A stream can outlive its source: a mapping change cancels the source while its streams are still open.
            assert(change < 0, "😱 Reference counting (\(change)) of non existant sourece '\(id)'")
            return
        }
        let result = max(0, Int(o.referenceCount) + change)
        gushSources[id]?.referenceCount = UInt(result)
        if result > 0 {
            gushSources[id]?.cancelTimestamp = nil
        }
        else if cancellingGracePeriodInNanoseconds > 0 {
            let timestamp = DispatchTime.now()
            gushSources[id]?.cancelTimestamp = timestamp
            Task { [sleep = cancellingGracePeriodInNanoseconds] in
                guard
                    (try? await Task.sleep(nanoseconds: sleep)) != nil,
                    gushSources[id]?.cancelTimestamp == timestamp
                else {
                    return
                }
                cancel(task: id)
            }
        }
        else {
            cancel(task: id)
        }
    }
    
    /// Stops the source and frees its route, so that the next subscriber to the route starts the source afresh.
    func cancel(task id: Source.GushID) {
        guard let gushSource = gushSources.removeValue(forKey: id) else {
            return
        }
        gushSource.task.cancel()
        if sourceIDs[gushSource.route] == id {
            sourceIDs[gushSource.route] = nil
        }
    }
}


