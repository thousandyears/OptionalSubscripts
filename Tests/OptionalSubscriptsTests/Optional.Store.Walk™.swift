//
// github.com/screensailor 2021
//

@testable import OptionalSubscripts

/// How the store reads and writes its tree, by key and by index, at depth.
final class OptionalStoreWalk™: Hopes {
    
    typealias Route = Optional<Any>.Route
    
    struct Heart: Codable, Equatable, Sendable {
        var colour: String
        var size: Int
    }
    
    final class Leaf: Sendable {
        let name = "leaf"
    }
    
    private func json(_ o: Any?.Store) async throws -> String {
        try await o.json(.sortedKeys).string()
    }
    
    private func isEmpty(_ o: Any?.Store) async -> Bool {
        do {
            _ = try await o.json()
            return false
        } catch Optional<Any>.JSONSerializationError.isNil {
            return true
        } catch {
            return false
        }
    }
    
    func test_set_and_get_at_depth() async throws {
        
        let o = Any?.Store()
        
        await o.set("a", "b", 2, "c", to: 1)
        await o.set("a", "b", 0, to: "zero")
        await o.set("a", "d", to: [10, 20, 30])
        await o.set("e", to: ["f": ["g": true]])
        
        try await hope(that: json(o)) == #"{"a":{"b":["zero",null,{"c":1}],"d":[10,20,30]},"e":{"f":{"g":true}}}"#
        
        try await hope(that: o.get("a", "b", 2, "c")) == 1
        try await hope(that: o.get("a", "b", 0)) == "zero"
        try await hope(that: o.get("a", "b", 2)) == ["c": 1]
        try await hope(that: o.get("a", "d")) == [10, 20, 30]
        try await hope(that: o.get("a", "d", 1)) == 20
        try await hope(that: o.get("e", "f", "g")) == true
        try await hope(that: o.get("e")) == ["f": ["g": true]]
        
        let leaf = Leaf()
        await o.set("a", "b", 1, "leaf", to: leaf)
        let read: Leaf = try await o.get("a", "b", 1, "leaf")
        hope.true(read === leaf)
    }
    
    func test_get_of_nothing_throws_nil_at_the_route() async throws {
        
        let o = Any?.Store(["a": [1, nil, 3] as [Int?]])
        
        let nothing: [Route] = [["a", 1], ["a", 3], ["a", -1], ["a", "b"], ["b"], ["a", 0, "c"], ["a", 0, 0]]
        
        for route in nothing {
            do {
                let _: Int = try await o.get(route)
                hope.less("Expected nothing at \(route)")
            } catch let Optional<Any>.Store.Error.nilAt(route: at) {
                hope(at) == route
            }
        }
        
        try await hope(that: o.get("a", 0)) == 1
        try await hope(that: o.get("a", 2)) == 3
    }
    
    func test_arrays_by_index() async throws {
        
        let o = Any?.Store()
        
        await o.set("list", 3, to: "d")
        try await hope(that: json(o)) == #"{"list":[null,null,null,"d"]}"#
        
        await o.set("list", 1, to: "b")
        try await hope(that: json(o)) == #"{"list":[null,"b",null,"d"]}"#
        
        await o.set("list", -1, to: "never")
        try await hope(that: json(o)) == #"{"list":[null,"b",null,"d"]}"#
        
        await o.set("list", 3, to: nil)
        try await hope(that: json(o)) == #"{"list":[null,"b"]}"#
        
        await o.set("list", 1, "x", 0, to: 1)
        try await hope(that: json(o)) == #"{"list":[null,{"x":[1]}]}"#
        
        await o.set("list", 1, "x", 0, to: nil)
        await hope(that: isEmpty(o)) == true
        
        await o.set("typed", to: [1, 2, 3])
        await o.set("typed", 1, to: "two")
        await o.set("typed", 4, to: 5)
        try await hope(that: json(o)) == #"{"typed":[1,"two",3,null,5]}"#
        try await hope(that: o.get("typed", 2)) == 3
        
        await o.set(to: ["a", "b"])
        await o.set(1, 0, to: "c")
        try await hope(that: json(o)) == #"["a",["c"]]"#
        try await hope(that: o.get(1, 0)) == "c"
    }
    
    func test_a_write_replaces_what_is_not_its_kind_of_container() async throws {
        
        let o = Any?.Store(["a": "scalar", "b": [1, 2], "c": ["x": 1]] as [String: any Sendable])
        
        await o.set("a", "k", to: 1)
        await o.set("b", "k", to: 2)
        await o.set("c", 1, to: 3)
        try await hope(that: json(o)) == #"{"a":{"k":1},"b":{"k":2},"c":[null,3]}"#
        
        await o.set("a", "k", to: nil)
        await o.set("b", to: nil)
        try await hope(that: json(o)) == #"{"c":[null,3]}"#
        
        await o.set("c", 1, "deep", "er", to: nil)
        await hope(that: isEmpty(o)) == true
    }
    
    func test_stream_at_depth() async throws {
        
        let o = Any?.Store()
        
        let above = await o.stream("a", bufferingPolicy: .unbounded)
        let at = await o.stream("a", 1, "b", as: Int.self, bufferingPolicy: .unbounded)
        let below = await o.stream("a", 1, "b", "c", 0, as: String.self, bufferingPolicy: .unbounded)
        let aside = await o.stream("a", 0, as: Int.self, bufferingPolicy: .unbounded)
        
        await o.set("a", 1, "b", to: 5)
        await o.set("a", to: [7, ["b": ["c": ["x", "y"]]]] as [any Sendable])
        await o.set("a", 1, "b", "c", 0, to: "z")
        await o.batch([(["a", 0], 8), (["a", 1, "b"], 6)])
        
        var heardAbove: [String] = []
        for await value in above.prefix(5) {
            let any: Any? = value
            heardAbove.append((try? any.json(.sortedKeys).string()) ?? "nil")
        }
        var heardAt: [Int?] = []
        for await value in at.prefix(5) {
            heardAt.append(value)
        }
        var heardBelow: [String?] = []
        for await value in below.prefix(5) {
            heardBelow.append(value)
        }
        var heardAside: [Int?] = []
        for await value in aside.prefix(3) {
            heardAside.append(value)
        }
        
        hope(heardAbove) == [
            "nil",
            #"[null,{"b":5}]"#,
            #"[7,{"b":{"c":["x","y"]}}]"#,
            #"[7,{"b":{"c":["z","y"]}}]"#,
            #"[8,{"b":6}]"#,
        ]
        hope(heardAt) == [nil, 5, nil, nil, 6]
        hope(heardBelow) == [nil, nil, "x", "z", nil]
        hope(heardAside) == [nil, 7, 8]
    }
    
    func test_data_is_read_from_outside_the_store() async throws {
        
        let o = Any?.Store(["a": [1, 2]])
        
        let any: Any? = await o.data
        hope(any["a", 1] as? Int) == 2
    }
    
    func test_typed_decode_at_depth() async throws {
        
        let o = Any?.Store()
        let red = Heart(colour: "red", size: 1)
        
        let hearts = await o.stream("hearts", 1, as: Heart.self, bufferingPolicy: .unbounded)
        
        await o.set("hearts", to: [red, ["colour": "blue", "size": 2] as [String: any Sendable]] as [any Sendable])
        await o.set("hearts", 1, "size", to: 3)
        await o.set("hearts", 1, "size", to: "big")
        
        var heard: [Heart?] = []
        for await heart in hearts.prefix(4) {
            heard.append(heart)
        }
        hope(heard) == [nil, Heart(colour: "blue", size: 2), Heart(colour: "blue", size: 3), nil]
        
        try await hope(that: o.get("hearts", 0, as: Heart.self)) == red
        try await hope(that: o.get("hearts", 1, "colour")) == "blue"
        
        await o.set("hearts", 1, "size", to: 4)
        try await hope(that: o.get("hearts", 1, as: Heart.self)) == Heart(colour: "blue", size: 4)
        
        do {
            _ = try await o.get("hearts", 1, "colour", as: Heart.self)
            hope.less("Expected a casting error")
        } catch let error as CastingError<(any Sendable)?> {
            hope(error.value as? String) == "blue"
            hope(error.route) == ["hearts", 1, "colour"]
            hope.true(error.from == String.self)
        }
    }
    
    func test_transaction_at_depth() async throws {
        
        let o = Any?.Store(["list": [["n": 0]]])
        
        let stream = await o.stream("list", 1, "n", as: Int.self, bufferingPolicy: .unbounded)
        
        await o.transaction { o in
            await o.set("list", 1, "n", to: 1)
            await o.set("list", 2, to: ["n": 2])
            do {
                try await o.transaction { o in
                    await o.set("list", 1, "n", to: 100)
                    await o.set("list", 0, to: nil)
                    throw Any?.Store.Error.nilAt(route: [])
                }
            } catch {}
            await o.transaction { o in
                await o.set("list", 1, "n", to: 3)
            }
            try? await hope(that: o.get("list", 0, "n")) == 0
        }
        
        try await hope(that: json(o)) == #"{"list":[{"n":0},{"n":3},{"n":2}]}"#
        
        do {
            try await o.transaction { o in
                await o.set("list", to: nil)
                throw Any?.Store.Error.nilAt(route: [])
            }
        } catch {}
        
        try await hope(that: json(o)) == #"{"list":[{"n":0},{"n":3},{"n":2}]}"#
        
        var heard: [Int?] = []
        for await n in stream.prefix(2) {
            heard.append(n)
        }
        hope(heard) == [nil, 3]
    }
}
