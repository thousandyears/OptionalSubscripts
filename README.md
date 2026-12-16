# Optional Subscripts
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Tests](https://github.com/screensailor/OptionalSubscripts/actions/workflows/tests.yml/badge.svg)](https://github.com/screensailor/OptionalSubscripts/actions/workflows/tests.yml)

All equality expressions in this document return `true`:
```swift
import OptionalSubscripts

var 📦: Any?

📦 = nil
📦 = []
📦 = [:]

📦[] = "👋"
try 📦[] == "👋"

📦["one"] = 1
try 📦["one"] == 1

📦["one", 2] = 2
try 📦["one", 2] == 2

📦["one", 10] = nil
try 📦["one"] as [Int?] == [nil, nil, 2]

📦["one", 2] = ["three": 4]
try 📦["one", 2, "three"] == 4
try 📦[\.["one"][2]["three"]] == 4
        
📦["one", 2] = nil
📦["one"] == nil

📦["one", "two"] = nil
📦[] == nil

```

The package includes `Any?.Store` actor with routed streams, batch updates and atomic transactions:
```swift
let o = Any?.Store()

let stream = await o.stream("me", 2, "you").filter(String.self).prefix(3)

Task {
    var hearts: [String] = []
    
    for await o in stream {
        hearts.append(o)
    }
    
    hearts == ["❤️", "💛", "💚"]
}

await o.set("me", 2, "you", to: "❤️")
await o.set("me", 2, to: ["you": "💛"])
await o.set("me", to: [nil, nil, ["you": "💚"]])

```

A stream can carry the type of its values:
```swift
struct Heart: Codable, Sendable {
    var colour: String
}

await o.set("heart", to: Heart(colour: "red"))

for await heart in await o.stream("heart", as: Heart.self) {
    // heart is a Heart?, nil where there is no value or it is not a Heart
}
```

A transaction is isolated. It belongs to the task that runs its closure and the tasks that closure starts. A `set`, `batch` or `transaction` from any other task is held until the outermost transaction ends, then applied in the order it arrived, as a change set of its own:
```swift
try await o.transaction { o in
    await o.set("x", to: 1)                                // part of the transaction
    await Task.detached { await o.set("y", to: 1) }.value  // held: applied when the transaction ends
    throw CancellationError()                              // drops x, and y is still applied
}
```

A nested transaction keeps its own writes: it hands them to the transaction around it when it ends, and drops them if it throws. Nested transactions may run at the same time. `Dictionary.Store` transactions follow the same rules.

The package also includes `Any?.Pond` actor that turns a chunky data source (like a document-oriented database) into routed data streams of arbitrary granularity:

```swift 
let db = SomeDatabase() // conforms to Geyser protocol and streams entire documents
let pond = Any?.Pond(source: db)

await db.store.set("v/2.0/way/to", "my", "heart", to: "🤍")

var hearts = ""

loop:
for await heart in pond.stream("way", "to", "my", "heart").filter(String?.self) {  
    // observing a nested field in a versioned document ↑
    
    hearts += heart ?? ""
    
    switch heart {
    case nil   where hearts.isEmpty:
               await db.store.set("v/1.0/way/to", "my", "heart", to: "❤️")
    case "❤️": await db.store.set("v/1.0/way/to", "my", "heart", to: "💛")
    case "💛": await db.store.set("v/1.0/way/to", "my", "heart", to: "💚")
    case "💚": await db.setVersion(to: "v/2.0/")
    case "🤍": break loop
    default:   assertionFailure()
    }
}

hearts == "❤️💛💚🤍"

// the loop has ended and nobody is listening, so both sources are soon stopped:
await pond.gushSources["v/1.0/way/to"] == nil
await pond.gushSources["v/2.0/way/to"] == nil

```

... where:
```swift
protocol Geyser: Sendable {

    associatedtype GushID: Hashable & Sendable
    
    associatedtype Gushes: AsyncSequence & Sendable where Gushes.Element == (any Sendable)?
    
    associatedtype GushToRouteMapping: AsyncSequence & Sendable where GushToRouteMapping.Element == (id: GushID, route: Optional<Any>.Route)?

    func stream(_ gush: GushID) async -> Gushes
    
    func source(of route: Optional<Any>.Route) async -> GushToRouteMapping
}
```

A route no source serves is a stream that finishes at once, without a value: `source(of:)` says so with a first element of nil, or with a sequence that ends or throws without an element.

A source runs while somebody is listening. When its gushes finish it is forgotten, and the next subscriber starts it afresh. When its gushes throw, its subscribers' streams finish. The streams do not throw: what a source or a mapping threw is read from `pond.failures`.

And a bunch of other (hopefully) useful new API.

(Decent documentation and an overall statement of purpose is forthcoming 😜)
