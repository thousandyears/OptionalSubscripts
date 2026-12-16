//
// github.com/screensailor 2021
//

@testable import OptionalSubscripts

final class Pond™: Hopes {
    
    typealias Route = Optional<Any>.Route
    
    func test_versioning() async throws {
        
        let db = Database()
        let pond = Any?.Pond(source: db)
        
        await db.store.set("v/2.0/way/to", "my", "heart", to: "🤍")
        
        var hearts = ""
        
        loop:
        for await heart in pond.stream("way", "to", "my", "heart").filter(String?.self) {
            
            hearts += heart ?? ""
            
            switch heart {
            case nil   where hearts.isEmpty:
                       await db.store.set("v/1.0/way/to", "my", "heart", to: "❤️")
            case "❤️": await db.store.set("v/1.0/way/to", "my", "heart", to: "💛")
            case "💛": await db.store.set("v/1.0/way/to", "my", "heart", to: "💚")
            case "💚": await db.setVersion(to: "v/2.0/")
            case "🤍":
                await hope(that: pond.gushSources["v/1.0/way/to"]?.referenceCount) == nil
                await hope(that: eventually{ await pond.gushSources["v/2.0/way/to"]?.referenceCount == 1 }) == true
                break loop
            default:   hope.less("Unexpected: \(heart as Any)")
            }
        }

        hope(hearts) == "❤️💛💚🤍"
        
        // nobody is listening any more, so the source that replaced the first is stopped too
        await hope(that: eventually{ await pond.gushSources["v/2.0/way/to"] == nil }) == true
    }
    
    func test_reference_counting() async throws {

        let db = Database()
        let pond = Any?.Pond(source: db)

        await db.store.set("v/1.0/way/to", to: [
            "red": ["heart": "❤️"],
            "blue": ["heart": "💙"]
        ])
        
        let promise = (
            red: expectation(),
            blue: expectation()
        )
        
        let red = Task {
            for await heart in pond.stream("way", "to", "red", "heart").filter(String?.self) {
                hope(heart) == "❤️"
                promise.red.fulfill()
            }
        }
        
        let blue = Task {
            for await heart in pond.stream("way", "to", "blue", "heart").filter(String?.self) {
                hope(heart) == "💙"
                promise.blue.fulfill()
            }
        }

		await fulfillment(of: [promise.red, promise.blue], timeout: 1)
        
        await hope(that: pond.gushSources["v/1.0/way/to"]?.referenceCount) == 2
        
        red.cancel()
        
        await hope(that: eventually{ await pond.gushSources["v/1.0/way/to"]?.referenceCount == 1 }) == true
        
        blue.cancel()
        
        await hope(that: eventually{ await pond.gushSources["v/1.0/way/to"]?.referenceCount == nil }) == true
    }
    
    func test_a_route_can_be_subscribed_to_again_after_its_last_subscriber_left() async throws {

        let db = Database()
        let pond = Any?.Pond(source: db)

        await db.store.set("v/1.0/way/to", "my", "heart", to: "❤️")

        await hope(that: firstHeart(in: pond)) == "❤️"

        // the last subscriber left, so the source is stopped and its route is free
        await hope(that: eventually{ await pond.gushSources["v/1.0/way/to"] == nil }) == true
        await hope(that: eventually{ await pond.sourceIDs[["way", "to"]] == nil }) == true

        await db.store.set("v/1.0/way/to", "my", "heart", to: "💛")

        await hope(that: firstHeart(in: pond)) == "💛"
        await hope(that: db.streamCount) == 2
    }

    func test_a_subscriber_within_the_grace_period_reuses_the_live_source() async throws {

        let db = Database()
        let pond = Any?.Pond(source: db)
        let grace = 0.5

        await pond.setCancellingGracePeriod(to: grace)
        await db.store.set("v/1.0/way/to", "my", "heart", to: "❤️")

        await hope(that: firstHeart(in: pond)) == "❤️"

        // nobody is listening, and the source lives on for the grace period
        await hope(that: eventually{ await pond.gushSources["v/1.0/way/to"]?.cancelTimestamp != nil }) == true
        await hope(that: pond.gushSources["v/1.0/way/to"]?.referenceCount) == 0

        let heard = expectation()
        let again = Task {
            for await heart in pond.stream("way", "to", "my", "heart").filter(String?.self) {
                hope(heart) == "❤️"
                heard.fulfill()
            }
        }
        await fulfillment(of: [heard], timeout: 1)

        await hope(that: pond.gushSources["v/1.0/way/to"]?.referenceCount) == 1
        await hope(that: pond.gushSources["v/1.0/way/to"]?.cancelTimestamp) == nil
        await hope(that: db.streamCount) == 1

        // the grace period that began when the first subscriber left does not stop a source in use
        try await Task.sleep(seconds: grace * 1.5)
        await hope(that: pond.gushSources["v/1.0/way/to"]?.referenceCount) == 1

        again.cancel()

        // the last subscriber left again, and this time nobody came back
        await hope(that: eventually(within: grace * 6){ await pond.gushSources["v/1.0/way/to"] == nil }) == true
        await hope(that: db.streamCount) == 1
    }

    /// The first heart a new subscriber hears, or nil if it hears none within the time.
    func firstHeart(in pond: Any?.Pond<Database>, within seconds: Double = 1) async -> String? {
        let heard = expectation()
        let first = ValueStore<String?>(nil)
        let task = Task {
            for await heart in pond.stream("way", "to", "my", "heart").filter(String?.self) {
                await first.set(to: heart)
                heard.fulfill()
                break
            }
        }
        await fulfillment(of: [heard], timeout: seconds)
        task.cancel()
        return await first.value
    }

    func test_a_route_no_source_serves_finishes_at_once() async throws {

        for mapping in [Dry.Mapping.namesNoSource, .ends, .fails] {

            let pond = Any?.Pond(source: Dry(mapping: mapping))
            let finished = expectation(description: "\(mapping)")
            let heard = ValueStore(0)

            let subscriber = Task {
                for await _ in pond.stream("way", "to", "my", "heart") {
                    await heard.inout{ $0 += 1 }
                }
                finished.fulfill()
            }

            await fulfillment(of: [finished], timeout: 1)
            subscriber.cancel()

            await hope(that: heard.value) == 0
            await hope(that: pond.sourceIDs.isEmpty) == true
            await hope(that: pond.gushSources.isEmpty) == true
        }
    }

    func test_a_source_that_ends_is_removed_and_the_next_subscriber_starts_it_afresh() async throws {

        let tap = Tap(gushes: .ends)
        let pond = Any?.Pond(source: tap)

        let first = subscribe(to: ["water"], of: pond)

        // the source gushed once and ended: nothing of the source is left
        await hope(that: eventually{ await first.heard.value == ["💧1"] }) == true
        await hope(that: eventually{ await pond.gushSources.isEmpty }) == true
        await hope(that: pond.sourceIDs.isEmpty) == true
        await hope(that: eventually{ await tap.running == 0 }) == true

        // the next subscriber starts the source afresh, and the first, still listening, hears it too
        let second = subscribe(to: ["water"], of: pond)

        await hope(that: eventually{ await second.heard.value == ["💧2"] }) == true
        await hope(that: eventually{ await first.heard.value == ["💧1", "💧2"] }) == true
        await hope(that: tap.streamCount) == 2
        await hope(that: first.finished.value) == false

        first.task.cancel()
        second.task.cancel()
    }

    func test_a_source_that_fails_is_removed_ends_its_subscribers_streams_and_is_reported() async throws {

        let tap = Tap(gushes: .fails)
        let pond = Any?.Pond(source: tap)
        let failure = firstFailure(of: pond)

        let first = subscribe(to: ["water"], of: pond)

        await hope(that: eventually{ await first.finished.value }) == true
        await hope(that: eventually{ await pond.gushSources.isEmpty }) == true
        await hope(that: pond.sourceIDs.isEmpty) == true

        await hope(that: eventually{ await failure.value != nil }) == true
        let reported = await failure.value
        hope(reported?.origin) == .source("water")
        hope.true(reported?.error is Tap.Failure)

        // the route is free, so the next subscriber starts the source afresh
        let second = subscribe(to: ["water"], of: pond)
        await hope(that: eventually{ await second.finished.value }) == true
        await hope(that: tap.streamCount) == 2
    }

    func test_a_gush_ID_running_for_one_route_is_refused_for_another() async throws {

        let tap = Tap(id: "one for all")
        let pond = Any?.Pond(source: tap)
        let failure = firstFailure(of: pond)

        let a = subscribe(to: ["a"], of: pond)
        await hope(that: eventually{ await a.heard.value == ["💧1"] }) == true

        let b = subscribe(to: ["b"], of: pond)

        // the second route is refused: its stream finishes without a value, and the running source is untouched
        await hope(that: eventually{ await b.finished.value }) == true
        await hope(that: b.heard.value) == []
        await hope(that: tap.streamCount) == 1
        await hope(that: pond.sourceIDs) == [["a"]: "one for all"]
        await hope(that: pond.gushSources["one for all"]?.referenceCount) == 1

        await hope(that: eventually{ await failure.value != nil }) == true
        let reported = await failure.value
        hope(reported?.origin) == .mapping(["b"])
        hope(reported?.error as? Any?.Pond<Tap>.RouteConflict) == .init(id: "one for all", running: ["a"], refused: ["b"])

        a.task.cancel()

        // the last subscriber left, so nothing is left running
        await hope(that: eventually{ await pond.gushSources.isEmpty }) == true
        await hope(that: eventually{ await tap.running == 0 }) == true
    }

    func test_a_mapping_that_fails_after_naming_a_source_ends_the_stream_and_is_reported() async throws {

        let tap = Tap(mapping: .fails)
        let pond = Any?.Pond(source: tap)
        let failure = firstFailure(of: pond)

        let subscriber = subscribe(to: ["water"], of: pond)

        await hope(that: eventually{ await subscriber.finished.value }) == true
        await hope(that: eventually{ await pond.gushSources.isEmpty }) == true
        await hope(that: eventually{ await tap.running == 0 }) == true

        await hope(that: eventually{ await failure.value != nil }) == true
        let reported = await failure.value
        hope(reported?.origin) == .mapping(["water"])
        hope.true(reported?.error is Tap.Failure)
    }

    func test_a_mapping_that_names_no_source_after_naming_one_ends_the_stream() async throws {

        let tap = Tap(mapping: .thenNamesNoSource)
        let pond = Any?.Pond(source: tap)

        let subscriber = subscribe(to: ["water"], of: pond)

        await hope(that: eventually{ await subscriber.finished.value }) == true
        await hope(that: eventually{ await pond.gushSources.isEmpty }) == true
        await hope(that: eventually{ await tap.running == 0 }) == true
    }

    func test_a_mapping_that_ends_after_naming_a_source_leaves_the_stream_with_that_source() async throws {

        let tap = Tap(mapping: .ends)
        let pond = Any?.Pond(source: tap)

        let subscriber = subscribe(to: ["water"], of: pond)

        await hope(that: eventually{ await subscriber.heard.value == ["💧1"] }) == true
        await hope(that: pond.gushSources["water"]?.referenceCount) == 1
        await hope(that: subscriber.finished.value) == false

        subscriber.task.cancel()

        await hope(that: eventually{ await pond.gushSources.isEmpty }) == true
        await hope(that: eventually{ await tap.running == 0 }) == true
    }

    func test_a_mapping_that_fails_before_naming_a_source_is_reported() async throws {

        let pond = Any?.Pond(source: Dry(mapping: .fails))
        let failure = firstFailure(of: pond)

        for await _ in pond.stream("way", "to", "my", "heart") {}

        await hope(that: eventually{ await failure.value != nil }) == true
        let reported = await failure.value
        hope(reported?.origin) == .mapping(["way", "to", "my", "heart"])
        hope.true(reported?.error is Dry.Failure)
    }

    func test_a_source_whose_subscribers_all_leave_before_its_first_gush_is_stopped() async throws {

        let tap = Tap(gushes: .staysSilent)
        let pond = Any?.Pond(source: tap)

        let subscriber = subscribe(to: ["water"], of: pond)

        await hope(that: eventually{ await tap.running == 1 }) == true

        subscriber.task.cancel()

        await hope(that: eventually{ await pond.gushSources.isEmpty }) == true
        await hope(that: pond.sourceIDs.isEmpty) == true
        await hope(that: eventually{ await tap.running == 0 }) == true
    }

    func test_a_stopped_source_that_is_slow_to_end_does_not_touch_its_successor() async throws {

        for flow in [Tap.Flow.endsLateWhenStopped, .gushesLateWhenStopped] {

            let tap = Tap(gushes: flow)
            let pond = Any?.Pond(source: tap)

            let first = subscribe(to: ["water"], of: pond)
            await hope(that: eventually{ await first.heard.value == ["💧1"] }) == true

            first.task.cancel()
            await hope(that: eventually{ await pond.gushSources.isEmpty }) == true

            // the first source is stopped and has not ended yet, and the route is served afresh
            let second = subscribe(to: ["water"], of: pond)
            await hope(that: eventually{ await second.heard.value == ["💧2"] }) == true
            await hope(that: tap.running) == 2

            // the first source ends, with a last gush or without, and its successor is as it was
            await hope(that: eventually{ await tap.running == 1 }) == true
            try await Task.sleep(seconds: 0.05)
            await hope(that: pond.gushSources["water"]?.referenceCount) == 1
            await hope(that: second.heard.value) == ["💧2"]

            second.task.cancel()
            await hope(that: eventually{ await tap.running == 0 }) == true
        }
    }

    func test_a_subscriber_that_outlived_a_source_is_not_counted_against_its_successor() async throws {

        let db = Database()
        let pond = Any?.Pond(source: db)
        let route: Route = ["way", "to", "my", "heart"]

        await db.store.set("v/1.0/way/to", "my", "heart", to: "❤️")
        await db.store.set("v/2.0/way/to", "my", "heart", to: "🤍")

        // one subscriber sees version 1 stopped, replaced by version 2, and started again
        let old = subscribe(to: route, of: pond)
        await hope(that: eventually{ await old.heard.value == ["❤️"] }) == true
        await db.setVersion(to: "v/2.0/")
        await hope(that: eventually{ await old.heard.value == ["❤️", "🤍"] }) == true
        await db.setVersion(to: "v/1.0/")
        await hope(that: eventually{ await old.heard.value == ["❤️", "🤍", "❤️"] }) == true

        let new = subscribe(to: route, of: pond)
        await hope(that: eventually{ await new.heard.value == ["❤️"] }) == true
        await hope(that: eventually{ await pond.gushSources["v/1.0/way/to"]?.referenceCount == 2 }) == true

        old.task.cancel()

        // the subscriber that left is counted once, so the source lives on for the one that stayed
        await hope(that: eventually{ await pond.gushSources["v/1.0/way/to"]?.referenceCount == 1 }) == true
        try await Task.sleep(seconds: 0.1)
        await hope(that: pond.gushSources["v/1.0/way/to"]?.referenceCount) == 1

        await db.store.set("v/1.0/way/to", "my", "heart", to: "💛")
        await hope(that: eventually{ await new.heard.value == ["❤️", "💛"] }) == true

        new.task.cancel()
    }

    /// A subscriber to the route: the strings it has heard, and whether its stream has ended.
    func subscribe<Source>(to route: Route, of pond: Any?.Pond<Source>) -> (heard: ValueStore<[String]>, finished: ValueStore<Bool>, task: Task<Void, Never>) {
        let heard = ValueStore<[String]>([])
        let finished = ValueStore(false)
        let task = Task {
            for await value in pond.stream(route) {
                guard let value = value as? String else { continue }
                await heard.inout{ $0.append(value) }
            }
            await finished.set(to: true)
        }
        return (heard, finished, task)
    }

    /// The first failure the pond reports, once it has.
    func firstFailure<Source>(of pond: Any?.Pond<Source>) -> ValueStore<Any?.Pond<Source>.Failure?> {
        let first = ValueStore<Any?.Pond<Source>.Failure?>(nil)
        let failures = pond.failures
        let listening = Task {
            for await failure in failures {
                await first.set(to: failure)
                break
            }
        }
        addTeardownBlock { listening.cancel() }
        return first
    }

    func test_live_mapping_update() async throws {
		
		let db = Database()
		let pond = Any?.Pond(source: db)
		let rnd = Any?.RandomRoutes(
			keys: ["a", "b", "c"],
			indices: [],
			keyBias: 1,
			length: 4...9,
			seed: 7
        )
        
        let routes = Array(Set(rnd.generate(count: 1_000)))
		
		for version in 1...3 {
			for route in routes {
				let route = db.route(for: route, version: version)
				await db.store.set(route, to: "✅ v\(version)")
			}
		}

        actor Result {
			
			var values: [Optional<Any>.Route: String?] = [:]
			var promise: (count: Int, expectation: XCTestExpectation)?
			
			func set(_ route: Optional<Any>.Route, to value: String?) {
				values[route] = value
				if let promise, values.count == promise.count {
					promise.expectation.fulfill()
					self.promise = nil
				}
			}
			
			func clear(thenFulfill expectation: XCTestExpectation, at count: Int) {
				values = [:]
				promise = (count, expectation)
			}
		}
		
		let result = Result()
		let first = expectation()
		
		await result.clear(thenFulfill: first, at: routes.count)

		for route in routes {
			Task.detached {
				for await value in pond.stream(route) {
					await result.set(route, to: value as? String)
				}
			}
		}

		await fulfillment(of: [first], timeout: 1)

		for route in routes {
			let v1 = db.route(for: route, version: 1)
			let v3 = db.route(for: route, version: 3)
			let l = (try? await db.store.get(v1, as: String.self)) == "✅ v1"
			let r = (try? await db.store.get(v3, as: String.self)) == "✅ v3"
			hope(l) == r
		}
		
		let v1 = await result.values
		hope.true(v1.compactMap(\.value).allSatisfy{ $0 == "✅ v1" })
		
        let second = expectation()
        await result.clear(thenFulfill: second, at: routes.count)
        
        await db.setVersion(to: "v/3.0/")
        
        await fulfillment(of: [second], timeout: 1)
        
        let v3 = await result.values
        
        hope.true(v3.compactMap(\.value).allSatisfy{ $0 == "✅ v3" })
        hope(v1.keys) == v3.keys
	}
}

extension Pond™ {
    
    actor Database: Geyser {
        
        typealias Gushes = AsyncStream<(any Sendable)?>
        typealias GushToRouteMapping = AsyncStream<(id: String, route: Route)?>
        
        let version = ValueStore("v/1.0/")
        
        let gushRouteCount = 2
        
        let store = Any?.Store()

        /// How many times a gush stream has been asked for: once per source started.
        private(set) var streamCount = 0
		
		nonisolated func route(for route: Route, version: Int) -> Route {
			let key = "v/\(version).0/\(route.prefix(2).joined(separator: "/"))"
			return [.key(key)] + route.dropFirst(2)
		}
        
        func setVersion(to version: String) async {
            await self.version.set(to: version)
        }
        
        func stream(_ gush: String) async -> Gushes {
            streamCount += 1
            return await store.stream(.key(gush))
        }
        
        func source(of route: Route) async -> GushToRouteMapping {
            let versions = await version.stream()
            return AsyncStream { continuation in
                guard route.count >= gushRouteCount else {
                    continuation.yield(nil)
                    return
                }
                let route = Array(route.prefix(gushRouteCount))
                let ƒ = Task {
                    for await version in versions {
                        let gush = version + route.map(\.description).joined(separator: "/")
                        continuation.yield((gush, route))
                    }
                }
                continuation.onTermination = { @Sendable _ in
                    ƒ.cancel()
                }
            }
        }
    }

    /// A geyser with one scripted source for each route: the route is its own gush route.
    actor Tap: Geyser {

        enum Flow: Sendable {
            /// The source gushes once and stays open.
            case staysOpen
            /// The source never gushes, and stays open.
            case staysSilent
            /// The source gushes once and finishes.
            case ends
            /// The source gushes once and throws.
            case fails
            /// The source gushes once and stays open. Stopped, it takes a while to end.
            case endsLateWhenStopped
            /// The source gushes once and stays open. Stopped, it takes a while, then gushes once more and ends.
            case gushesLateWhenStopped
        }

        /// Gushes that can outlast the task that iterates them: what they do once that task is cancelled is scripted.
        struct Gushes: AsyncSequence, Sendable {

            typealias Element = (any Sendable)?

            let base: AsyncThrowingStream<(any Sendable)?, Error>
            let flow: Flow
            let ended: @Sendable () async -> Void

            /// Says that the gushes are over when their iterator is let go.
            final class Iteration: Sendable {

                let ended: @Sendable () async -> Void

                init(ended: @escaping @Sendable () async -> Void) {
                    self.ended = ended
                }

                deinit {
                    Task { [ended] in await ended() }
                }
            }

            struct AsyncIterator: AsyncIteratorProtocol {

                var base: AsyncThrowingStream<(any Sendable)?, Error>.AsyncIterator
                let flow: Flow
                let iteration: Iteration
                var isOver = false

                mutating func next() async throws -> (any Sendable)?? {
                    guard !isOver else {
                        return nil
                    }
                    if let gush = try await base.next() {
                        return gush
                    }
                    isOver = true
                    switch flow {
                    case .endsLateWhenStopped, .gushesLateWhenStopped:
                        await Task.detached{ try? await Task.sleep(seconds: 0.1) }.value
                    default:
                        break
                    }
                    return flow == .gushesLateWhenStopped ? .some("🥀") : nil
                }
            }

            func makeAsyncIterator() -> AsyncIterator {
                AsyncIterator(base: base.makeAsyncIterator(), flow: flow, iteration: Iteration(ended: ended))
            }
        }

        enum Mapping: Sendable {
            /// The mapping names the source and stays open.
            case staysOpen
            /// The mapping names the source and finishes.
            case ends
            /// The mapping names the source, then names no source.
            case thenNamesNoSource
            /// The mapping names the source and throws.
            case fails
        }

        struct Failure: Error {}

        typealias GushToRouteMapping = AsyncThrowingStream<(id: String, route: Route)?, Error>

        /// The gush ID named for every route, or nil to name each route's first key.
        let id: String?
        let gushes: Flow
        let mapping: Mapping

        /// How many times a gush stream has been asked for: once per source started.
        private(set) var streamCount = 0
        /// How many gush streams are open.
        private(set) var running = 0

        init(id: String? = nil, gushes: Flow = .staysOpen, mapping: Mapping = .staysOpen) {
            self.id = id
            self.gushes = gushes
            self.mapping = mapping
        }

        func stream(_ gush: String) async -> Gushes {
            streamCount += 1
            running += 1
            let drop = "💧\(streamCount)"
            let base = AsyncThrowingStream<(any Sendable)?, Error> { [gushes] continuation in
                switch gushes {
                case .staysOpen, .endsLateWhenStopped, .gushesLateWhenStopped:
                    continuation.yield(drop)
                case .staysSilent:
                    break
                case .ends:
                    continuation.yield(drop)
                    continuation.finish()
                case .fails:
                    continuation.yield(drop)
                    continuation.finish(throwing: Failure())
                }
            }
            return Gushes(base: base, flow: gushes) { await self.stopped() }
        }

        func stopped() {
            running -= 1
        }

        func source(of route: Route) async -> GushToRouteMapping {
            AsyncThrowingStream { [id, mapping] continuation in
                continuation.yield((id ?? route[0].description, route))
                switch mapping {
                case .staysOpen: break
                case .ends: continuation.finish()
                case .thenNamesNoSource: continuation.yield(nil)
                case .fails: continuation.finish(throwing: Failure())
                }
            }
        }
    }

    /// A geyser with no source for any route.
    struct Dry: Geyser {

        enum Mapping: Sendable {
            /// The mapping yields nil and stays open.
            case namesNoSource
            /// The mapping finishes without an element.
            case ends
            /// The mapping throws without an element.
            case fails
        }

        struct Failure: Error {}

        typealias Gushes = AsyncStream<(any Sendable)?>
        typealias GushToRouteMapping = AsyncThrowingStream<(id: String, route: Route)?, Error>

        let mapping: Mapping

        func stream(_ gush: String) async -> Gushes {
            AsyncStream{ $0.finish() }
        }

        func source(of route: Route) async -> GushToRouteMapping {
            AsyncThrowingStream { continuation in
                switch mapping {
                case .namesNoSource: continuation.yield(nil)
                case .ends: continuation.finish()
                case .fails: continuation.finish(throwing: Failure())
                }
            }
        }
    }
}
