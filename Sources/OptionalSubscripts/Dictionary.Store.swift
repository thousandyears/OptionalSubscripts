//
// github.com/screensailor 2021
//

public extension Dictionary where Key: Sendable, Value: Sendable {
    
    actor Store {
        
        public typealias BatchUpdates = [(Key, Value?)]
        public typealias TransactionLevel = UInt

        public var dictionary: Dictionary
        
        typealias ID = UInt
        typealias Subject = [ID: AsyncStream<Value?>.Continuation]

        var count: UInt = 0
        var subscriptions: [Key: Subject] = [:]

        var transactions = Transactions<(Key, Value?)>()

        public init(_ dictionary: Dictionary = [:]) { self.dictionary = dictionary }
    }
}

public extension Dictionary.Store {
    
    typealias BufferingPolicy = AsyncStream<Value?>.Continuation.BufferingPolicy

    func stream(_ key: Key, bufferingPolicy: BufferingPolicy = .bufferingNewest(1)) -> AsyncStream<Value?> {
        AsyncStream(bufferingPolicy: bufferingPolicy) { continuation in
            self.insert(continuation, for: key)
        }
    }

    private func insert(_ continuation: AsyncStream<Value?>.Continuation, for key: Key) {
        continuation.yield(dictionary[key])
        count += 1
        let id = count
        subscriptions[key, default: [:]][id] = continuation
        continuation.onTermination = { @Sendable [weak self] termination in
            guard let self = self else { return }
            Task {
                await self.remove(continuation: id, for: key)
            }
        }
    }

    private func remove(continuation id: ID, for key: Key) {
        subscriptions[key]?[id] = nil
        if subscriptions[key]?.isEmpty == true {
            subscriptions[key] = nil
        }
    }
}

public extension Dictionary.Store {
    
    /// Whether a transaction is open on the store, whichever task opened it.
    var isInTransaction: Bool {
        transactions.outermost != nil
    }
    
    /// How many open transactions of this store the calling task is inside. Zero for a task outside them all.
    var transactionLevel: TransactionLevel {
        transactions.level(of: TransactionScope.current)
    }

    /// Run the closure, then apply what it wrote as one batch, or none of it if the closure throws.
    ///
    /// The rules are those of `Any?.Store.transaction`: the transaction belongs to the task that runs the closure and
    /// to the tasks that inherit from it, a nested transaction has its own writes, and a `set`, a `batch` or a
    /// `transaction` from any other task is held until the outermost transaction ends.
    func transaction(_ updates: (Dictionary.Store) async throws -> ()) async rethrows {
        try await transact { try await updates(self) }
    }
    
    func batch(_ updates: BatchUpdates) {
        write(.batch(updates))
    }

    func set(_ key: Key, to value: Value?) {
        write(.set((key, value)))
    }
}

extension Dictionary.Store: TransactionalStore {
    
    func apply(_ change: Transactions<(Key, Value?)>.Change) {
        switch change {
        case let .set((key, value)):
            dictionary[key] = value
            subscriptions[key]?.values.forEach { $0.yield(value) }
        case let .batch(updates):
            var array: [Key] = []
            var set: Set<Key> = []
            for (key, value) in updates {
                dictionary[key] = value
                if set.insert(key).inserted {
                    array.append(key)
                }
            }
            for key in array {
                let value = dictionary[key]
                subscriptions[key]?.values.forEach { $0.yield(value) }
            }
        }
    }
}

public extension Dictionary.Store {
    
    func get(_ key: Key) throws -> Value {
        guard let o = dictionary[key] else {
            throw Error.nilAt(key: key)
        }
        return o
    }
}

public extension Dictionary.Store {
    
    @inlinable subscript<A>(_ key: Key, as a: A.Type = A.self) -> A {
        get throws {
            try get(key)
        }
    }

    func get<A>(_ key: Key, as a: A.Type = A.self) throws -> A {
        guard let any = dictionary[key] else {
            throw Error.nilAt(key: key)
        }
        guard let a = any as? A else {
            throw Error.casting(key: key, from: type(of: any), to: A.self)
        }
        return a
    }
}

public extension Dictionary.Store {
    
    enum Error: Swift.Error {
        case nilAt(key: Key)
        case casting(key: Key, from: Any.Type, to: Any.Type)
    }
}
