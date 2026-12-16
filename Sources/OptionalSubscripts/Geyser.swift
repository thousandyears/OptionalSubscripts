//
// github.com/screensailor 2021
//

public protocol Geyser: Sendable {

    associatedtype GushID: Hashable & Sendable
    
    associatedtype Gushes: AsyncSequence & Sendable where Gushes.Element == (any Sendable)?
    
    associatedtype GushToRouteMapping: AsyncSequence & Sendable where GushToRouteMapping.Element == (id: GushID, route: Optional<Any>.Route)?

    func stream(_ gush: GushID) async -> Gushes
    
    func source(of route: Optional<Any>.Route) async -> GushToRouteMapping
}
