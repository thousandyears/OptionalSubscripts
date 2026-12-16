@testable import OptionalSubscripts

/// Opened once, by one task, to let one waiting task continue.
private struct Gate: Sendable {
    
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    
    init() {
        (stream, continuation) = AsyncStream.makeStream()
    }
    
    func open() {
        continuation.yield()
    }
    
    func wait() async {
        for await _ in stream { break }
    }
}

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
    
    func test_write_from_another_task_is_not_rolled_back_with_a_transaction() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        do {
            try await o.transaction { o in
                await o.set("a", to: 1)
                await Task.detached { await o.set("b", to: 1) }.value
                await Task.detached { await o.batch([(["c"], 1)]) }.value
                throw Failure()
            }
            hope.less("Expected the transaction to throw")
        } catch {}
        
        hope(told.lines) == ["b=1", "b=1 c=1"]
        try await hope(that: o.get()) == ["b": 1, "c": 1]
    }
    
    func test_write_from_another_task_is_its_own_change_set() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        await o.transaction { o in
            await o.set("a", to: 1)
            await Task.detached { await o.set("b", to: 1) }.value
            await Task.detached { await o.batch([(["c"], 1), (["d"], 1)]) }.value
            await o.set("a", to: 2)
            
            // held until the transaction ends
            hope(told.lines) == []
            await hope(that: try? o.get("b", as: Int.self)) == nil
        }
        
        hope(told.lines) == ["a=2", "a=2 b=1", "a=2 b=1 c=1 d=1"]
        try await hope(that: o.get()) == ["a": 2, "b": 1, "c": 1, "d": 1]
    }
    
    func test_tasks_started_by_a_transaction_join_it() async throws {
        
        let o = Any?.Store()
        let other = Any?.Store()
        let told = await o.told()
        let toldByOther = await other.told()
        
        do {
            try await o.transaction { o in
                async let child: () = o.set("child", to: 1)
                await child
                await Task { await o.set("task", to: 1) }.value
                await Task { await o.transaction { o in await o.set("nested", to: 1) } }.value
                
                // through a transaction on another store, which is not part of this one
                await other.transaction { other in
                    await other.set("other", to: 1)
                    await o.set("through", to: 1)
                }
                throw Failure()
            }
            hope.less("Expected the transaction to throw")
        } catch {}
        
        hope(told.lines) == []
        hope(toldByOther.lines) == ["other=1"]
        
        await o.transaction { o in
            async let child: () = o.set("child", to: 2)
            await child
            await Task { await o.transaction { o in await o.set("nested", to: 2) } }.value
            hope(told.lines) == []
        }
        
        hope(told.lines) == ["child=2 nested=2"]
    }
    
    func test_task_that_outlives_its_transaction_is_outside_the_next() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        let release = Gate()
        var late: Task<Void, Never>?
        
        await o.transaction { o in
            late = Task {
                await release.wait()
                await o.set("late", to: 1)
            }
        }
        
        do {
            try await o.transaction { o in
                await o.set("a", to: 1)
                release.open()
                await late?.value
                throw Failure()
            }
        } catch {}
        
        hope(told.lines) == ["late=1"]
    }
    
    func test_held_writes_and_transactions_apply_in_arrival_order() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        var waiting: [Task<Void, Never>] = []
        
        await o.transaction { o in
            await o.set("a", to: 1)
            await Task.detached { await o.set("x", to: 1) }.value
            
            // a transaction from another task cannot be awaited here: it does not start until this one ends
            waiting.append(Task.detached {
                await o.transaction { o in
                    await o.set("x", to: 2)
                    await Task.detached { await o.set("x", to: 4) }.value
                }
            })
            await hope(that: eventually { await o.held.count == 2 }) == true
            
            waiting.append(Task.detached {
                try? await o.transaction { o in
                    await o.set("x", to: "rolled back")
                    throw Failure()
                }
            })
            await hope(that: eventually { await o.held.count == 3 }) == true
            
            await Task.detached { await o.set("x", to: 3) }.value
            
            hope(told.lines) == []
        }
        
        for task in waiting {
            await task.value
        }
        
        hope(told.lines) == ["a=1", "a=1 x=1", "a=1 x=2", "a=1 x=3", "a=1 x=4"]
        try await hope(that: o.get()) == ["a": 1, "x": 4]
        await hope(that: o.held.count) == 0
        await hope(that: o.isInTransaction) == false
    }
    
    func test_dictionary_write_from_another_task_is_not_rolled_back_with_a_transaction() async throws {
        
        let o = [String: Int].Store()
        
        do {
            try await o.transaction { o in
                await o.set("a", to: 1)
                await Task.detached { await o.set("b", to: 1) }.value
                await Task.detached { await o.batch([("c", 1)]) }.value
                throw Failure()
            }
            hope.less("Expected the transaction to throw")
        } catch {}
        
        await hope(that: o.dictionary) == ["b": 1, "c": 1]
    }
    
    func test_dictionary_write_from_another_task_is_applied_after_the_transaction() async throws {
        
        let o = [String: Int].Store()
        
        await o.transaction { o in
            await o.set("x", to: 1)
            await Task.detached { await o.set("x", to: 2) }.value
            await Task.detached { await o.batch([("y", 2)]) }.value
            await o.set("x", to: 3)
            await o.batch([("y", 3)])
            
            // held until the transaction ends
            await hope(that: o.dictionary) == [:]
        }
        
        await hope(that: o.dictionary) == ["x": 2, "y": 2]
    }
    
    func test_dictionary_transaction_from_another_task_waits_its_turn() async throws {
        
        let o = [String: Int].Store()
        
        var waiting: Task<Void, Never>?
        
        await o.transaction { o in
            await o.set("x", to: 1)
            waiting = Task.detached {
                await o.transaction { o in
                    await o.set("x", to: 2)
                }
            }
            await hope(that: eventually { await o.held.count == 1 }) == true
            await hope(that: o.transactionLevel) == 1
            await o.set("x", to: 3)
        }
        await waiting?.value
        
        await hope(that: o.dictionary) == ["x": 2]
        await hope(that: o.isInTransaction) == false
    }
    
    func test_sibling_transactions_keep_their_own_writes() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        let (committingOpened, throwingOpened, committingWrote, throwingEnded) = (Gate(), Gate(), Gate(), Gate())
        
        await o.transaction { o in
            await o.set("outer", to: 1)
            
            async let committing: () = o.transaction { o in
                committingOpened.open()
                await throwingOpened.wait()
                await o.set("before", to: 1)
                committingWrote.open()
                await throwingEnded.wait()
                await o.set("after", to: 1)
            }
            async let throwing: () = {
                await committingOpened.wait()
                try? await o.transaction { o in
                    throwingOpened.open()
                    await committingWrote.wait()
                    await o.set("thrown", to: 1)
                    throw Failure()
                }
                throwingEnded.open()
            }()
            _ = await (committing, throwing)
        }
        
        // what the committing sibling wrote before the other threw, and after, and nothing the other wrote
        hope(told.lines) == ["after=1 before=1 outer=1"]
    }
    
    func test_dictionary_sibling_transactions_keep_their_own_writes() async throws {
        
        let o = [String: Int].Store()
        
        let (committingOpened, throwingOpened, committingWrote, throwingEnded) = (Gate(), Gate(), Gate(), Gate())
        
        await o.transaction { o in
            await o.set("outer", to: 1)
            
            async let committing: () = o.transaction { o in
                committingOpened.open()
                await throwingOpened.wait()
                await o.set("committed", to: 1)
                committingWrote.open()
                await throwingEnded.wait()
            }
            async let throwing: () = {
                await committingOpened.wait()
                try? await o.transaction { o in
                    throwingOpened.open()
                    await committingWrote.wait()
                    await o.set("thrown", to: 1)
                    throw Failure()
                }
                throwingEnded.open()
            }()
            _ = await (committing, throwing)
        }
        
        await hope(that: o.dictionary) == ["outer": 1, "committed": 1]
    }
    
    func test_sibling_transactions_report_their_own_level() async throws {
        
        let o = Any?.Store()
        
        let (firstOpened, secondOpened) = (Gate(), Gate())
        
        await o.transaction { o in
            async let first: () = o.transaction { o in
                firstOpened.open()
                await secondOpened.wait()
                await hope(that: o.transactionLevel) == 2
            }
            async let second: () = {
                await firstOpened.wait()
                await o.transaction { o in
                    await hope(that: o.transactionLevel) == 2
                    secondOpened.open()
                }
            }()
            _ = await (first, second)
            await hope(that: o.transactionLevel) == 1
        }
        await hope(that: o.transactionLevel) == 0
    }
    
    func test_task_that_outlives_a_nested_transaction_writes_to_the_one_around_it() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        let release = Gate()
        var late: Task<Void, Never>?
        
        await o.transaction { o in
            await o.transaction { o in
                await o.set("nested", to: 1)
                late = Task {
                    await release.wait()
                    await o.set("late", to: 1)
                    await hope(that: o.transactionLevel) == 1
                }
            }
            release.open()
            await late?.value
            hope(told.lines) == []
        }
        
        hope(told.lines) == ["late=1 nested=1"]
    }
    
    func test_nested_transaction_that_outlives_the_outermost_is_its_own_change_set() async throws {
        
        let o = Any?.Store()
        let told = await o.told()
        
        let (opened, release) = (Gate(), Gate())
        var late: Task<Void, Never>?
        
        await o.transaction { o in
            await o.set("a", to: 1)
            late = Task {
                await o.transaction { o in
                    await o.set("late", to: 1)
                    opened.open()
                    await release.wait()
                    await o.set("other", to: 1)
                }
            }
            await opened.wait()
        }
        
        hope(told.lines) == ["a=1"]
        
        release.open()
        await late?.value
        
        hope(told.lines) == ["a=1", "a=1 late=1 other=1"]
        await hope(that: o.isInTransaction) == false
    }
}
