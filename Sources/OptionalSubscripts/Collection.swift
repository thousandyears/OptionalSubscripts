//
// github.com/screensailor 2021
//

extension Collection {
    
    var unlessEmpty: Self? {
        isEmpty ? nil : self
    }

    /// Every route above this one, nearest first, down to and including the empty route.
    /// The empty route has none.
    var lineage: [SubSequence] {
        isEmpty ? [] : (0..<count).reversed().map { prefix($0) }
    }
}

public extension BidirectionalCollection {

    func get<Key: Hashable & Sendable, Value: Sendable>(_ key: Key) throws -> Value where Element == (Key, Value?)  {
        guard let o = last(where: { $0.0 == key })?.1 else {
            throw [Key: Value].Store.Error.nilAt(key: key)
        }
        return o
    }
}

public extension RangeReplaceableCollection where Self: BidirectionalCollection {

    mutating func set<Key: Hashable, Value>(_ key: Key, to value: Value?) where Element == (Key, Value?) {
        append((key, value))
    }
}
