//
// github.com/screensailor 2021
//

@testable import OptionalSubscripts

final class OptionalStore™: Hopes {
    
    typealias Route = Optional<Any>.Route
    
    func test_stream() async throws {
        
        let o = Any?.Store()
        let route = ["way", "to", "my", "heart"] as Route
        
        await o.set(route, to: "?")
        
    forloop:
        for await heart in await o.stream(route) {
            switch heart as? String {
                case "?":  await o.set(route, to: "❤️")
                case "❤️": await o.set(route, to: "💛")
                case "💛": await o.set(route, to: "💚")
                case "💚": break forloop
                default:
                    hope.less("Unexpected: '\(heart as Any)'")
                    break forloop
            }
        }
    }
    
    func test_publisher() async throws {
        
        let o = Any?.Store()
        let route = ["way", "to", "my", "heart"] as Route
        
        await o.set(route, to: "?")
        
        var bag: Set<AnyCancellable> = []
        let promise = expectation()
        
        await o.publisher(for: route).filter(String.self).sink { heart in
            Task {
                switch heart {
                    case "?":  await o.set(route, to: "❤️")
                    case "❤️": await o.set(route, to: "💛")
                    case "💛": await o.set(route, to: "💚")
                    case "💚": promise.fulfill()
                    default:
                        hope.less("Unexpected: '\(heart as Any)'")
                        promise.fulfill()
                }
            }
        }.store(in: &bag)
        
        await fulfillment(of: [promise], timeout: 1)
    }
    
    func test_update_upstream() async throws {
        
        let o = Any?.Store()
        
        await o.set("a", 2, "c", to: "?")
        
    forloop:
        for await heart in await o.stream("a", 2, "c") {
            switch heart as? String {
                case "?":  await o.set("a", 2, to: ["c": "❤️"])
                case "❤️": await o.set("a", 2, to: ["c": "💛"])
                case "💛": await o.set("a", 2, to: ["c": "💚"])
                case "💚": break forloop
                default:
                    hope.less("Unexpected: '\(heart as Any)'")
                    break forloop
            }
        }
    }
    
    func test_root_hears_a_deep_write() async throws {
        
        let o = Any?.Store()
        let heard = Heard()
        
        let listening = Task {
            for await root in await o.stream() {
                await heard.append((root as Any?)["a", "b"] as? Int)
            }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        await o.set("a", "b", to: 1)
        await o.batch([(["a", "c"], 2), (["a", "b"], 2)])
        try await Task.sleep(nanoseconds: 200_000_000)
        listening.cancel()
        
        let values = await heard.values
        hope(values) == [nil, 1, 2]
    }
    
    func test_lineage_reaches_the_root() {
        hope(["a", "b", "c"].lineage.map(Array.init)) == [["a", "b"], ["a"], []]
        hope(["a"].lineage.map(Array.init)) == [[]]
        hope([String]().lineage.map(Array.init)) == []
    }
    
    func test_update_downstream() async throws {
        
        let o = Any?.Store()
        
        await o.set("a", 2, "c", to: "?")
        
    forloop:
        for await heart in await o.stream("a", 2) {
            switch heart as? [String: String] {
                case ["c": "?"]:  await o.set("a", 2, "c", to: "❤️")
                case ["c": "❤️"]: await o.set("a", 2, "c", to: "💛")
                case ["c": "💛"]: await o.set("a", 2, "c", to: "💚")
                case ["c": "💚"]: break forloop
                default:
                    hope.less("Unexpected: '\(heart as Any)'")
                    break forloop
            }
        }
    }
}

extension OptionalStore™ {
    
    func test_unchecked_sendable() async throws {
        
        final class Heart: Sendable {
            let colour = "❤️"
        }
        
        hope(MemoryLayout<Any?>.size) == MemoryLayout<(any Sendable)?>.size
        hope(MemoryLayout<Any?>.alignment) == MemoryLayout<(any Sendable)?>.alignment
        
        let string: Any? = "❤️"
        let dictionary: Any? = ["a": 1, "b": [2, 3]] as [String: any Sendable]
        let heart: Any? = Heart()
        let none: Any? = nil
        
        hope(string.uncheckedSendable as? String) == "❤️"
        hope((dictionary.uncheckedSendable as Any?)["b", 1] as? Int) == 3
        hope((heart.uncheckedSendable as? Heart)?.colour) == "❤️"
        hope.true(none.uncheckedSendable == nil)
        
        let o = Any?.Store()
        
        await o.set("a", to: ["b": Heart(), "c": 3] as [String: any Sendable])
        
        let colour = await Task.detached {
            for await heart in await o.stream("a", "b") {
                return (heart as? Heart)?.colour
            }
            return nil
        }.value
        
        hope(colour) == "❤️"
        try await hope(that: o.get("a", "c")) == 3
    }
    
    func test_10_000_subscriptions() async throws {
        
        let routes = Any?.RandomRoutes(
            keys: "abcde".map(String.init),
            indices: Array(1...3),
            keyBias: 0.8,
            length: 5...20,
            seed: 4
        ).generate(count: 10_000)
        
        let o = Any?.Store()
        let o2 = Any?.Store()
        
        let promise = expectation()
        
        for route in routes {
            Task {
                for await o in await o.stream(route, bufferingPolicy: .unbounded).filter(String.self) {
                    await o2.set(route, to: o)
                    if route == routes.last {
                        promise.fulfill()
                    }
                }
            }
        }
        
        for route in routes {
            await o.set(route, to: "✅")
        }
        
        await fulfillment(of: [promise], timeout: 1)
        
        let original = try await o.json().string()
        let copy = try await o2.json().string()
        
        hope(copy) == original
    }

    func test_thread_safety() async throws {
        
        let ƒ: (String) -> [Optional<Any>.Route] = { alphabet in
            Any?.RandomRoutes(
                keys: alphabet.map(String.init),
                indices: [],
                keyBias: 1,
                length: 2...7,
                seed: 7
            ).generate(count: 1_000)
        }
        
        let high = ƒ("AB")
        let low = ƒ("ab")
        
        let o = Any?.Store()
        var results: [Data] = []
        
        for _ in 1...10 {
            
            let promise = (
                high: expectation(),
                low: expectation()
            )
            
            Task.detached {
                for route in high {
                    await o.set(route, to: "✅")
                }
                promise.high.fulfill()
            }
            
            Task.detached {
                for route in low {
                    await o.set(route, to: "✅")
                }
                promise.low.fulfill()
            }
            
            await fulfillment(of: [promise.high, promise.low], timeout: 1)
            
            try await results.append(o.json())
        }
        
        hope.true(results.dropFirst().allSatisfy{ $0 == results.first! })
    }
    
    func test_batch() async throws {
        
        let routes = Any?.RandomRoutes(
            keys: "abc".map(String.init),
            indices: Array(1...2),
            keyBias: 0.8,
            length: 3...12,
            seed: 4
        ).generate(count: 10_000)
        
        let o = Any?.Store()
        let o2 = Any?.Store()
        
        let count = ValueStore((o: 0, o2: 0))
        let bb = ValueStore((any Sendable)?.none)
        
        let bbRoute: Route = ["b", "b"]
        
        Task {
            for await _ in await o.stream(bbRoute, bufferingPolicy: .unbounded) {
                await count.inout{ count in
                    count.o += 1
                }
            }
        }
        
        Task {
            for await o in await o2.stream(bbRoute, bufferingPolicy: .unbounded) {
                await count.inout{ count in
                    count.o2 += 1
                }
                await bb.set(to: o)
            }
        }
        
        let promise = expectation()
        
        Task {
            
            var updates = BatchUpdates()
            
            for route in routes {
                await o.set(route, to: "✅")
                updates.append((route, "✅"))
            }
            
            await o2.batch(updates)
            
            promise.fulfill()
        }
        
        await fulfillment(of: [promise], timeout: 10)
        
        let unbatched = try await o.json(.sortedKeys)
        let batched = try await o2.json(.sortedKeys)
        hope(unbatched) == batched
        
        let bbUnbatched = try await o.json(at: bbRoute, .sortedKeys)
        let bbBatched = try await (bb.value as Any?).json(.sortedKeys)
        
        hope(bbBatched) == bbUnbatched
        await hope(that: count.value.o2) == 2  // initial nil, followed by the batch update
        await hope(that: count.value.o) == 678 // not batched
    }
    
    func test_batch_with_publisher() async throws {
        
        let routes = Any?.RandomRoutes(
            keys: "abc".map(String.init),
            indices: Array(1...2),
            keyBias: 0.8,
            length: 3...12,
            seed: 4
        ).generate(count: 10_000)
        
        let o = Any?.Store()
        let o2 = Any?.Store()
        
        var bag: Set<AnyCancellable> = []
        var count = (o: 0, o2: 0)
        var bb: Any?
        
        let bbRoute: Route = ["b", "b"]
        
        await o.publisher(for: bbRoute, bufferingPolicy: .unbounded).sink { o in
            count.o += 1
        }.store(in: &bag)
        
        await o2.publisher(for: bbRoute, bufferingPolicy: .unbounded).sink { o in
            count.o2 += 1
            bb = o
        }.store(in: &bag)
        
        let promise = expectation()
        
        Task {
            
            var updates = BatchUpdates()
            
            for route in routes {
                updates.append((route, "✅"))
                await o.set(route, to: "✅")
                await Task.yield()
            }
            
            await o2.batch(updates)
            
            await Task.yield()
            
            promise.fulfill()
        }
        
        await fulfillment(of: [promise], timeout: 10)

        let unbatched = try await o.json(.sortedKeys)
        let batched = try await o2.json(.sortedKeys)
        hope(unbatched) == batched
        
        let bbUnbatched = try await o.json(at: bbRoute, .sortedKeys)
        let bbBatched = try bb.json(.sortedKeys)
        
        hope(bbBatched) == bbUnbatched
        hope(count.o2) == 2  // initial nil, followed by the batch update
        hope(count.o) == 678 // not batched
    }

    func test_transaction() async throws {
        
        let o = Any?.Store()
        
        let promise = expectation()
        var bag: Set<AnyCancellable> = []
        
        await o.publisher(for: "x", bufferingPolicy: .unbounded).filter(Int?.self).prefix(2).collect().sink { o in
            hope(o) == [nil, 3]
            promise.fulfill()
        }.store(in: &bag)
        
        await o.transaction { o in
            
            await o.set("x", to: 1)
            await o.set("y", to: 1)
            
            await o.transaction { o in
                
                await o.set("x", to: 2)
                await o.set("y", to: 2)
                
                do {
                    try await o.transaction { o in
                        
                        await o.set("z", to: 3)
                        throw Any?.Store.Error.nilAt(route: ["x"])
                    }
                } catch {}
                
                await o.transaction { o in
                    
                    await o.set("x", to: 3)
                    await o.set("y", to: 3)
                }
            }
        }
        
        try await hope(that: o[]) == ["x": 3, "y": 3]
        
        await fulfillment(of: [promise], timeout: 1)
    }
    
    func test_transaction_level() async throws {
        
        let o = Any?.Store()
        
        await o.transaction { o in
            
            await hope(that: o.transactionLevel) == 1
            
            await o.transaction { o in
                
                await hope(that: o.transactionLevel) == 2
                
                do {
                    try await o.transaction { o in
                        
                        await hope(that: o.transactionLevel) == 3
                        
                        throw Any?.Store.Error.nilAt(route: ["x"])
                    }
                } catch {}
                
                await o.transaction { o in
                    
                    await hope(that: o.transactionLevel) == 3
                }
            }
        }
    }
}

private actor Heard {
    var values: [Int?] = []
    func append(_ value: Int?) { values.append(value) }
}

extension OptionalStore™ {
    
    struct Heart: Codable, Equatable, Sendable {
        var colour: String
        var size: Int
    }
    
    func test_typed_stream() async throws {
        
        let o = Any?.Store()
        
        await o.set("a", "b", to: 1)
        
        let typed = await o.stream("a", "b", as: Int.self, bufferingPolicy: .unbounded)
        let untyped = await o.stream("a", "b", bufferingPolicy: .unbounded)
        
        await o.set("a", "b", to: "❤️")
        await o.set("a", to: ["b": 2])
        await o.set("a", to: nil)
        
        let ints = await Task.detached {
            await typed.prefix(4).reduce(into: []) { $0.append($1) }
        }.value
        
        var any: [String] = []
        for await o in untyped.prefix(4) {
            any.append(o.map{ "\($0)" } ?? "nil")
        }
        
        hope(ints) == [1, nil, 2, nil]
        hope(any) == ["1", "❤️", "2", "nil"]
    }
    
    func test_typed_stream_of_codable() async throws {
        
        let o = Any?.Store()
        let red = Heart(colour: "red", size: 1)
        let blue = Heart(colour: "blue", size: 2)
        
        await o.set("heart", to: red)
        
        let hearts = await o.stream("heart", as: Heart.self, bufferingPolicy: .unbounded)
        
        await o.set("heart", to: ["colour": "blue", "size": 2] as [String: any Sendable])
        await o.set("heart", to: ["colour": "green"])
        await o.set("heart", "size", to: 3)
        
        var result: [Heart?] = []
        for await heart in hearts.prefix(4) {
            result.append(heart)
        }
        
        hope(result) == [red, blue, nil, Heart(colour: "green", size: 3)]
        
        try await hope(that: o.get("heart", as: Heart.self)) == Heart(colour: "green", size: 3)
        try await hope(that: o.get("heart", "size", as: Int.self)) == 3
        try await hope(that: o.get("heart", "colour")) == "green"
        
        do {
            _ = try await o.get("heart", "colour", as: Heart.self)
            hope.less("Expected a casting error")
        } catch {
            guard error is any CastingFailure else {
                return hope.less("Unexpected: \(error)")
            }
        }
    }

    func test_failed_get_names_its_route() async throws {
        let o = Any?.Store()
        await o.set("a", "b", to: 1)
        for attempt in 0..<2 {
            do {
                if attempt == 0 {
                    _ = try await o.get("a", "b", as: String.self)
                } else {
                    _ = try await o.get("a", "b", as: NotDecodable.self)
                }
                hope.less("Expected a casting error")
            } catch let error as CastingError<(any Sendable)?> {
                hope(error.route) == ["a", "b"]
                hope("\(error)".contains("route: [a, b]")) == true
            } catch {
                hope.less("Unexpected: \(error)")
            }
        }
    }

    func test_failed_get_exposes_the_value() async throws {
        let o = Any?.Store()
        await o.set("a", to: 1)
        do {
            _ = try await o.get("a", as: String.self)
            hope.less("Expected a casting error")
        } catch let error as CastingError<(any Sendable)?> {
            hope(error.value as? Int) == 1
            hope(error.from == Int.self) == true
            hope(error.to == String.self) == true
        } catch {
            hope.less("Unexpected: \(error)")
        }
    }

    func test_failed_get_of_a_type_that_is_not_decodable_exposes_the_value() async throws {
        struct Plain {}
        let o = Any?.Store()
        await o.set("a", to: 1)
        do {
            _ = try await o.get("a", as: Plain.self)
            hope.less("Expected a casting error")
        } catch let error as CastingError<(any Sendable)?> {
            hope(error.value as? Int) == 1
        } catch {
            hope.less("Unexpected: \(error)")
        }
    }

    func test_one_catch_for_every_casting_failure() async throws {
        let o = Any?.Store()
        await o.set("a", to: 1)
        var caught: [any CastingFailure] = []
        do { _ = try await o.get("a", as: String.self) } catch let error as any CastingFailure { caught.append(error) }
        do { let any: Any? = 1; let _: String = try any.cast() } catch let error as any CastingFailure { caught.append(error) }
        hope(caught.count) == 2
        hope(caught.allSatisfy{ $0.to == String.self }) == true
        hope(caught[0] is CastingError<(any Sendable)?>) == true
        hope(caught[1] is CastingError<String>) == true
    }
}

private struct NotDecodable {}
