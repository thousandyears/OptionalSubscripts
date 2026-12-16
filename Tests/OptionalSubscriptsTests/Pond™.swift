//
// github.com/screensailor 2021
//

@testable import OptionalSubscripts

import Combine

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
		
		nonisolated func route(for route: Route, version: Int) -> Route {
			let key = "v/\(version).0/\(route.prefix(2).joined(separator: "/"))"
			return [.key(key)] + route.dropFirst(2)
		}
        
        func setVersion(to version: String) async {
            await self.version.set(to: version)
        }
        
        func stream(_ gush: String) async -> Gushes {
            await store.stream(.key(gush))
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
}
