//
// github.com/screensailor 2021
//

public protocol Geyser: Sendable {

    associatedtype GushID: Hashable & Sendable
    
    associatedtype Gushes: AsyncSequence & Sendable where Gushes.Element == (any Sendable)?
    
    associatedtype GushToRouteMapping: AsyncSequence & Sendable where GushToRouteMapping.Element == (id: GushID, route: Optional<Any>.Route)?

    func stream(_ gush: GushID) async -> Gushes
    
    /// The source that serves the route, and each source that replaces it.
    ///
    /// A first element of nil says that no source serves the route, and so does a sequence that ends or throws
    /// without an element: the subscriber's stream then finishes at once.
    func source(of route: Optional<Any>.Route) async -> GushToRouteMapping
}
