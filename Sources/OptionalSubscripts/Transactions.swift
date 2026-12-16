/// One open transaction. The task that runs the transaction's closure carries it, as do the tasks that inherit
/// from that task, which is how a store tells a call from inside the transaction from any other.
final class TransactionScope: Sendable {
    
    @TaskLocal static var current: TransactionScope?
    
    /// The transaction this one was opened inside, on this store or another.
    let enclosing: TransactionScope?
    
    init(enclosing: TransactionScope?) {
        self.enclosing = enclosing
    }
}

/// The transactions of one store: the writes each open scope has collected, and what waits for the outermost to end.
struct Transactions<Update: Sendable> {
    
    /// One change set. A store applies a `set` and a `batch` of one write differently, so they stay apart.
    enum Change {
        case set(Update)
        case batch([Update])
        
        var updates: [Update] {
            switch self {
            case let .set(update): [update]
            case let .batch(updates): updates
            }
        }
    }
    
    /// What arrived from outside the open transaction, and waits for it to end.
    enum Held {
        case change(Change)
        case transaction(TransactionScope, CheckedContinuation<Void, Never>)
    }
    
    /// The transaction that owns the store, if one is open.
    private(set) var outermost: TransactionScope?
    
    private(set) var held: [Held] = []
    
    /// The writes of each open scope, in the order they were made. A scope is open while it has a list here.
    private var updates: [ObjectIdentifier: [Update]] = [:]
    
    /// The innermost open transaction of this store that the scope is, or was opened inside.
    func innermost(from scope: TransactionScope?) -> TransactionScope? {
        var next = scope
        while let scope = next {
            if updates[ObjectIdentifier(scope)] != nil { return scope }
            next = scope.enclosing
        }
        return nil
    }
    
    /// How many open transactions of this store the scope is inside, itself included.
    func level(of scope: TransactionScope?) -> UInt {
        var level: UInt = 0
        var next = innermost(from: scope)
        while let scope = next {
            level += 1
            next = innermost(from: scope.enclosing)
        }
        return level
    }
    
    /// Take a change made from the scope: into the transaction the scope is inside, or into the queue where another
    /// transaction owns the store. Returns the change where neither holds, for the caller to apply now.
    mutating func admit(_ change: Change, from scope: TransactionScope?) -> Change? {
        if let scope = innermost(from: scope) {
            updates[ObjectIdentifier(scope)]?.append(contentsOf: change.updates)
        } else if outermost != nil {
            held.append(.change(change))
        } else {
            return change
        }
        return nil
    }
    
    /// Open the scope, nested where it was opened inside an open transaction. Returns false where another
    /// transaction owns the store: the caller then waits with `hold`.
    mutating func open(_ scope: TransactionScope) -> Bool {
        if innermost(from: scope.enclosing) == nil {
            guard outermost == nil else {
                return false
            }
            outermost = scope
        }
        updates[ObjectIdentifier(scope)] = []
        return true
    }
    
    /// Queue the scope. The continuation is resumed once the scope has been opened as the outermost transaction.
    mutating func hold(_ scope: TransactionScope, _ continuation: CheckedContinuation<Void, Never>) {
        held.append(.transaction(scope, continuation))
    }
    
    /// Close the scope and return the change sets to apply now, in order.
    ///
    /// A nested scope that commits hands its writes to the transaction it was opened inside, and one that rolls back
    /// drops them. The outermost returns its writes as one change set, then what was held as far as the next
    /// transaction, which then owns the store.
    mutating func close(_ scope: TransactionScope, committing: Bool) -> [Change] {
        let written = updates.removeValue(forKey: ObjectIdentifier(scope)) ?? []
        guard scope === outermost else {
            return committing ? [admit(.batch(written), from: scope.enclosing)].compactMap{ $0 } : []
        }
        var changes: [Change] = committing ? [.batch(written)] : []
        outermost = nil
        while !held.isEmpty {
            switch held.removeFirst() {
            case let .change(change):
                changes.append(change)
            case let .transaction(next, continuation):
                _ = open(next)
                continuation.resume()
                return changes
            }
        }
        return changes
    }
}

/// A store whose writes go through `Transactions`.
protocol TransactionalStore: Actor {
    
    associatedtype Update: Sendable
    
    var transactions: Transactions<Update> { get set }
    
    /// Apply one committed change set to the data, and tell the subscribers.
    func apply(_ change: Transactions<Update>.Change)
}

extension TransactionalStore {
    
    var held: [Transactions<Update>.Held] {
        transactions.held
    }
    
    /// Apply the change now, or leave it with the open transaction: see `Transactions.admit`.
    func write(_ change: Transactions<Update>.Change) {
        if let change = transactions.admit(change, from: TransactionScope.current) {
            apply(change)
        }
    }
    
    /// Run the closure in a transaction scope of its own, then commit the scope, or roll it back if the closure throws.
    func transact(_ updates: () async throws -> ()) async rethrows {
        let scope = TransactionScope(enclosing: TransactionScope.current)
        if !transactions.open(scope) {
            await withCheckedContinuation { transactions.hold(scope, $0) }
        }
        do {
            try await TransactionScope.$current.withValue(scope) {
                try await updates()
            }
        }
        catch {
            transactions.close(scope, committing: false).forEach(apply)
            throw error
        }
        transactions.close(scope, committing: true).forEach(apply)
    }
}
