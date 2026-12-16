//
// github.com/screensailor 2021
//

import Dispatch // TODO: #if canImport

public extension Optional where Wrapped == Any {
    
    /// Routed streams of a chunky source's values: a source is started for its first subscriber and stopped
    /// after its last has left.
    ///
    /// Everything the pond knows of a running source is in its one record in `gushSources`. A record is added
    /// by the first subscriber the source's mapping sends to it, and removed when the source ends:
    ///
    /// - its last subscriber left, and the cancelling grace period, if any, passed with nobody back,
    /// - another source took over its route,
    /// - or its gushes finished or threw.
    ///
    /// A source that has ended leaves nothing behind, so the next subscriber to its route starts it afresh.
    ///
    /// The subscribers of a source whose gushes finished keep their streams, and hear what the next source writes there.
    /// The subscribers of a source whose gushes threw have their streams finished, and the error is given to `failures`.
    ///
    /// A gush ID runs once, at one route. A mapping that names a running gush ID for another route is refused:
    /// that subscriber's stream finishes, and a `RouteConflict` is given to `failures`.
    actor Pond<Source> where Source: Geyser {

        public let source: Source
        public let store: Optional<Any>.Store
        
        /// What went wrong in the source's mappings and gushes, which the streams themselves cannot say: they only finish.
        /// For one reader. The newest 16 failures are held until read.
        public nonisolated let failures: AsyncStream<Failure>
        
        public private(set) var cancellingGracePeriodInNanoseconds: UInt64 = 0
        
        /// The running sources, by gush ID.
        public private(set) var gushSources: [Source.GushID: GushSource] = [:]
        
        private let failed: AsyncStream<Failure>.Continuation
        private var subscriberCount: UInt = 0

        /// A running source: where it gushes, and who is listening.
        public struct GushSource: Sendable {
            
            /// The route the source's gushes are written to.
            public let route: Route
            
            /// When the last subscriber left, while the source lives on for the cancelling grace period.
            public fileprivate(set) var cancelTimestamp: DispatchTime?
            
            /// How many subscribers the source has, those still waiting for its first gush among them.
            public var referenceCount: UInt { UInt(subscribers.count) }
            
            /// The subscribers waiting for the source's first gush, or nil once it has gushed.
            public var pendingContinuations: [PendingContinuation]? { hasGushed ? nil : Array(subscribers.values) }
            
            fileprivate var subscribers: [UInt: Subscriber] = [:]
            fileprivate var hasGushed = false
            fileprivate let task: Task<(), Never>
        }

        /// One call of `stream(_:)`.
        public struct Subscriber: Sendable {
            
            public let route: Route
            public let limit: BufferingPolicy
            
            fileprivate let id: UInt
            fileprivate let values: AsyncStream<Value>.Continuation
            fileprivate let firstGush: AsyncStream<Never>.Continuation
        }
        
        /// A failure the pond could not give to a subscriber, and where it came from.
        public struct Failure: Sendable {
            
            public enum Origin: Sendable, Equatable {
                /// The source's mapping for the route threw, or named a gush ID running for another route.
                case mapping(Route)
                /// The gushes of the source threw.
                case source(Source.GushID)
            }
            
            public let origin: Origin
            public let error: any Error
        }
        
        /// A mapping named a gush ID that is running for another route.
        public struct RouteConflict: Error, Equatable {
            public let id: Source.GushID
            public let running: Route
            public let refused: Route
        }

        public typealias Value = (any Sendable)?
        public typealias Continuation = AsyncStream<AsyncStream<Value>>.Continuation
        public typealias PendingContinuation = Subscriber

        public init(source: Source, store: Optional<Any>.Store = .init()) {
            self.source = source
            self.store = store
            (failures, failed) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(16))
        }
        
        deinit {
            failed.finish()
        }
    }
}

public extension Optional.Pond where Wrapped == Any {
    
    /// The gush ID of the running source that serves each gush route.
    var sourceIDs: [Route: Source.GushID] {
        gushSources.reduce(into: [:]) { $0[$1.value.route] = $1.key }
    }
    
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
    ///
    /// The stream of a served route finishes when its source's gushes throw, when the mapping names no source (nil)
    /// or throws, and when the mapping names a gush ID that is running for another route. The stream does not throw:
    /// what was thrown is given to `failures`. A value gushed just before a throw may not be heard.
    ///
    /// The stream stays open, with the values already at the route, when its source's gushes finish, and when
    /// the mapping ends after naming a source.
    @inlinable nonisolated func stream(_ route: Location..., bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> Stream {
        stream(route, bufferingPolicy: bufferingPolicy)
    }
    
    /// The values at the route, from the source that serves it. A route no source serves is a stream that finishes at once.
    nonisolated func stream<Route>(_ route: Route, bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> Stream where Route: Collection, Route.Index == Int, Route.Element == Location {
        let route = Array(route)
        return AsyncStream { streams in
            let (stream, values) = AsyncStream<Value>.makeStream()
            let subscription = Task {
                await subscribe(to: route, yielding: values, limit: bufferingPolicy)
            }
            values.onTermination = { @Sendable _ in
                subscription.cancel()
            }
            streams.yield(stream)
            streams.finish()
        }.flatMap{ $0 }
    }
}

private extension Optional.Pond where Wrapped == Any {
    
    /// One subscriber, from its first mapping to its leaving: follows the source's mapping for the route from source
    /// to source, and returns when the subscriber's stream has finished.
    func subscribe(to route: Route, yielding values: AsyncStream<Value>.Continuation, limit: BufferingPolicy) async {
        
        let (firstGush, gushed) = AsyncStream<Never>.makeStream()
        
        subscriberCount += 1
        let subscriber = Subscriber(route: route, limit: limit, id: subscriberCount, values: values, firstGush: gushed)
        
        let forwarding = Task { [store] in
            for await _ in firstGush {}
            guard !Task.isCancelled else {
                return
            }
            for await value in await store.stream(route, bufferingPolicy: limit) {
                values.yield(value)
            }
        }
        
        var joined: Source.GushID?
        
        defer {
            forwarding.cancel()
            if let joined {
                remove(subscriber, from: joined)
            }
            values.finish()
        }
        
        do {
            for try await next in await source.source(of: route) {
                if let joined, joined != next?.id {
                    remove(subscriber, from: joined)
                }
                joined = nil
                guard let next else {
                    return
                }
                try add(subscriber, to: next.id, at: next.route)
                joined = next.id
            }
        } catch {
            if !Task.isCancelled {
                failed.yield(Failure(origin: .mapping(route), error: error))
            }
            return
        }
        
        guard joined != nil else {
            return
        }
        
        await withTaskCancellationHandler {
            await forwarding.value
        } onCancel: {
            forwarding.cancel()
        }
    }
    
    /// Adds the subscriber to the running source, or starts the source for it, in place of any other source at the route.
    func add(_ subscriber: Subscriber, to id: Source.GushID, at route: Route) throws(RouteConflict) {
        
        if let running = gushSources[id] {
            guard running.route == route else {
                throw RouteConflict(id: id, running: running.route, refused: route)
            }
            gushSources[id]?.subscribers[subscriber.id] = subscriber
            gushSources[id]?.cancelTimestamp = nil
            if running.hasGushed {
                subscriber.firstGush.finish()
            }
            return
        }
        
        if let replaced = gushSources.first(where: { $0.value.route == route }) {
            stop(replaced.key)
        }
        
        gushSources[id] = GushSource(
            route: route,
            subscribers: [subscriber.id: subscriber],
            task: Task { await gush(from: id, to: route) }
        )
    }
    
    /// Takes the subscriber from the source, if it is still there. The source that loses its last subscriber stops,
    /// at once or after the cancelling grace period.
    func remove(_ subscriber: Subscriber, from id: Source.GushID) {
        
        guard
            gushSources[id]?.subscribers.removeValue(forKey: subscriber.id) != nil,
            gushSources[id]?.subscribers.isEmpty == true
        else {
            return
        }
        
        guard cancellingGracePeriodInNanoseconds > 0 else {
            return stop(id)
        }
        
        let timestamp = DispatchTime.now()
        gushSources[id]?.cancelTimestamp = timestamp
        
        Task { [sleep = cancellingGracePeriodInNanoseconds] in
            guard
                (try? await Task.sleep(nanoseconds: sleep)) != nil,
                gushSources[id]?.cancelTimestamp == timestamp
            else {
                return
            }
            stop(id)
        }
    }
    
    /// Stops the source and forgets it. Its task is cancelled exactly when its record is removed here,
    /// so a task that finds itself cancelled has no record.
    func stop(_ id: Source.GushID) {
        gushSources.removeValue(forKey: id)?.task.cancel()
    }
    
    /// The life of a source's task: writes each gush to the route, and removes the source's record when its gushes end.
    /// Gushes that finish leave the subscribers listening to the route. Gushes that throw finish their streams.
    func gush(from id: Source.GushID, to route: Route) async {
        
        var failure: (any Error)?
        
        do {
            for try await gush in await source.stream(id) {
                guard !Task.isCancelled else {
                    return
                }
                await store.set(route, to: gush)
                guard !Task.isCancelled else {
                    return
                }
                didGush(from: id)
            }
        } catch {
            failure = error
        }
        
        guard
            !Task.isCancelled,
            let ended = gushSources.removeValue(forKey: id)
        else {
            return
        }
        
        if let failure {
            failed.yield(Failure(origin: .source(id), error: failure))
        }
        for subscriber in ended.subscribers.values {
            if failure == nil {
                subscriber.firstGush.finish()
            } else {
                subscriber.values.finish()
            }
        }
    }
    
    func didGush(from id: Source.GushID) {
        guard
            let gushSource = gushSources[id],
            !gushSource.hasGushed
        else {
            return
        }
        gushSources[id]?.hasGushed = true
        for subscriber in gushSource.subscribers.values {
            subscriber.firstGush.finish()
        }
    }
}
