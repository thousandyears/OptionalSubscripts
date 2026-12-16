//
// github.com/screensailor 2021
//

/// How a store walks its tree. The tree is `Sendable` all the way down: a dictionary by key, an array by index,
/// and any other `Sendable` value as a leaf.
extension Optional where Wrapped == any Sendable {
    
    /// The value at the route below this one. Nil where there is none.
    func value<Route>(at route: Route) -> Self where Route: Collection, Route.Element == Optional<Any>.Location {
        var value = self
        for location in route {
            guard value != nil else {
                return nil
            }
            value = value.child(at: location)
        }
        return value
    }
    
    /// Put the value at the route below this one, making the containers on the way where they are missing.
    /// Nil removes what is there, and with it each container that the removal leaves empty.
    mutating func set<Route>(_ newValue: Self, at route: Route) where Route: Collection, Route.Element == Optional<Any>.Location {
        guard let location = route.first else {
            self = newValue
            return
        }
        switch location {
        case let .key(key):
            var dictionary = self as? [String: any Sendable] ?? [:]
            self = nil
            var child = dictionary.removeValue(forKey: key)
            child.set(newValue, at: route.dropFirst())
            dictionary[key] = child
            self = dictionary.isEmpty ? nil : dictionary
        case let .index(index):
            guard index >= 0 else {
                return
            }
            var array = self as? [Self] ?? []
            self = nil
            array.append(contentsOf: repeatElement(nil, count: Swift.max(0, index - array.endIndex + 1)))
            var child = array[index]
            array[index] = nil
            child.set(newValue, at: route.dropFirst())
            array[index] = child
            while let last = array.last, last == nil {
                array.removeLast()
            }
            self = array.isEmpty ? nil : array
        }
    }
    
    /// The value one step below this one. Nil where this is not the container the location asks for, or has no such member.
    func child(at location: Optional<Any>.Location) -> Self {
        switch location {
        case let .key(key):
            return (self as? [String: any Sendable])?[key]
        case let .index(index):
            guard
                let array = self as? [Self],
                array.indices ~= index
            else {
                return nil
            }
            return array[index]
        }
    }
}
