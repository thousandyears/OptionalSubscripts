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
