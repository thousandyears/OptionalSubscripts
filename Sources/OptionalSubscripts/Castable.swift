//
// github.com/screensailor 2021
//

public protocol Castable {
    func cast<A>(to: A.Type) throws -> A
}

public extension Castable {

    func cast<A>(to: A.Type = A.self) throws -> A {
        guard let a = self as? A else {
            throw CastingError(describing: self, to: A.self)
        }
        return a
    }

    @inlinable func `as`<A>(_: A.Type = A.self) throws -> A {
        try cast(to: A.self)
    }
}

/// Every `CastingError`, whatever value it carries.
public protocol CastingFailure: Error {
    var from: Any.Type { get }
    var to: Any.Type { get }
}

public struct CastingError<Value: Sendable>: CastingFailure {

    public let value: Value
    public let from: Any.Type
    public let to: Any.Type
    /// Where in a store the value was read, when it was read from one.
    public let route: Optional<Any>.Route?

    public init(value: Value, from: Any.Type, to: Any.Type, route: Optional<Any>.Route? = nil) {
        self.value = value
        self.from = from
        self.to = to
        self.route = route
    }
}

public extension CastingError where Value == String {

    /// For a value that is not known to be `Sendable`: carries its description.
    init<A>(describing value: Any?, to: A.Type) {
        self.init(value: String(describing: value as Any), from: type(of: value), to: A.self)
    }
}

extension CastingError: CustomStringConvertible {

    public var description: String {
        let at = route.map { ", route: \($0)" } ?? ""
        return "\(CastingError.self)(from: \(from), to: \(to), value: \(value)\(at))"
    }
}
