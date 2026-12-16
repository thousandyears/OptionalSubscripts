@testable import OptionalSubscripts

/// What a subscriber to a whole `Any?.Store` was told: one line each time, the data it was handed as `key=value`
/// pairs in key order. The store tells such a subscriber once for each change set that writes a top-level key.
final class Told: @unchecked Sendable {
    
    // Unchecked because `told` is mutable. `lock` guards it.
    private let lock = NSLock()
    private var told: [String] = []
    
    var lines: [String] {
        lock.withLock{ told }
    }
    
    fileprivate func record(_ data: Any?) {
        let dictionary = data as? [String: Any] ?? [:]
        let pairs = dictionary.keys.sorted().map{ key in "\(key)=\(dictionary[key]!)" }
        lock.withLock{ told.append(pairs.joined(separator: " ")) }
    }
}

extension Optional.Store where Wrapped == Any {
    
    /// A record of each time from now that the store tells a subscriber to all of its data.
    func told() -> Told {
        let told = Told()
        count += 1
        subscriptions[[], inserting: Subject()][count] = { told.record($0) }
        return told
    }
}

final class Transactions™: Hopes {
    
    struct Failure: Error {}
    
    func test_subscribers_are_told_once_for_each_change_set() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        await o.set("a", to: 1)
        await o.batch([(["b"], 2), (["c"], "❤️")])
        await o.transaction { o in
            await o.set("a", to: 3)
            await o.batch([(["b"], 3)])
            await o.set("c", to: nil)
        }
        await o.batch([])
        await o.transaction { _ in }
        
        hope(told.lines) == [
            "a=1",
            "a=1 b=2 c=❤️",
            "a=3 b=3",
        ]
    }
    
    func test_rolled_back_transaction_changes_nothing() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        do {
            try await o.transaction { o in
                await o.set("x", to: 1)
                await o.batch([(["y"], 1)])
                throw Failure()
            }
            hope.less("Expected the transaction to throw")
        } catch {}
        
        hope(told.lines) == []
        await hope(that: try? o.get(as: [String: Int].self)) == nil
        
        await o.transaction { o in
            
            await o.set("x", to: 2)
            
            do {
                try await o.transaction { o in
                    await o.batch([(["y"], 2)])
                    throw Failure()
                }
            } catch {}
            
            await o.transaction { o in
                await o.batch([(["z"], 2)])
            }
            
            // nobody is told until the outermost transaction commits
            hope(told.lines) == []
        }
        
        hope(told.lines) == ["x=2 z=2"]
        try await hope(that: o.get()) == ["x": 2, "z": 2]
    }
}
