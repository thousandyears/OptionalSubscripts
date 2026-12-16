//
// github.com/screensailor 2021
//

public protocol Geyser: Sendable {

    associatedtype GushID: Hashable & Sendable
    
    associatedtype Gushes: AsyncSequence & Sendable where Gushes.Element == (any Sendable)?
    
    associatedtype GushToRouteMapping: AsyncSequence & Sendable where GushToRouteMapping.Element == (id: GushID, route: Optional<Any>.Route)?

    /// The gushes of the source, asked for each time the source is started. The pond stops iterating them when
    /// nobody is listening.
    ///
    /// Gushes that finish end the source: its subscribers keep their streams, and the next subscriber starts it afresh.
    /// Gushes that throw end the source and finish its subscribers' streams, and the pond reports the error.
    func stream(_ gush: GushID) async -> Gushes
    
    /// The source that serves the route, and each source that replaces it.
    ///
    /// A first element of nil says that no source serves the route, and so does a sequence that ends or throws
    /// without an element: the subscriber's stream then finishes at once.
    ///
    /// After a source is named, nil or a throw finishes the subscriber's stream, and the pond reports what was thrown.
    /// A sequence that ends leaves the subscriber with the source last named.
    ///
    /// A gush ID is written to one route: while a source runs, naming its gush ID with another route is refused,
    /// which finishes that subscriber's stream, and the pond reports the conflict.
    func source(of route: Optional<Any>.Route) async -> GushToRouteMapping
}
