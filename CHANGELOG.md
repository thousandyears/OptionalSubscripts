# Changelog

## Unreleased

### Subscriptions

- Fix: a subscriber to a route is told of a write at any depth below it. Before, a subscriber to the whole store (`stream()`) heard nothing of `set("a", "b", to: 1)`: the routes above a write stopped short of the empty route for any route longer than one.

### Pond

- Fix: a route can be subscribed to again after its last subscriber left. Stopping a source left its route marked as served by it, so the next subscriber to that route was never connected (an assertion failure in a debug build, silence in a release build). Stopping a source now frees its route, and the next subscriber starts the source afresh.
- Fix: a source with a cancelling grace period stops once the grace period passes with nobody listening. Its reference count stayed at 1 after the last subscriber left, so a subscriber that came back within the grace period took it to 2, and the source never stopped. The count now reaches 0, and a subscriber within the grace period reuses the live source and is counted once.
- Fix: a route no source serves says so. `stream(_:)` for such a route finishes at once, without a value, where it used to leave the subscriber waiting for ever. A `Geyser` says that no source serves a route with a first element of nil from `source(of:)`, or with a sequence that ends or throws without an element. A served route with no value there still yields nil and stays open, so the two can be told apart.

#### Sources, redesigned

Everything the pond knows of a running source is now one record in `gushSources`: its route, its subscribers, whether it has gushed, its grace period and its task. Before, that was spread over `sourceIDs`, `gushSources`, a reference count and a list of pending continuations, kept in step by hand. A subscriber is now known by identity, where it was a number added to a count.

- Fix: a source whose gushes finish or throw is removed and its route freed, so the next subscriber starts it afresh. Before, it stayed registered with a dead task, and new subscribers attached to a source that would never gush again.
- Fix: a gush ID runs once, at one route. A mapping that names a running gush ID for another route is refused: that subscriber's stream finishes, and a `RouteConflict` is reported. Before, the second source replaced the record of the first without stopping it, and the first ran on for ever.
- Fix: errors are no longer swallowed. `pond.failures` is a stream of what was thrown and where: by the mapping for a route, or by the gushes of a source. `Pond.Stream` still does not throw.
- Fix: a source whose subscribers all leave before its first gush is stopped. Before, it ran on for ever.
- Fix: a subscriber that outlived its source, and saw the same gush ID started again, no longer counts against the new source when it leaves. Before, the new source could be stopped under a subscriber still listening.
- Fix: a stopped source that is slow to end, or gushes once more as it ends, writes nothing and leaves its successor alone.
- A mapping change no longer leaves an unread stream behind for each source the subscriber has had.

Behaviour to know:

- When a source's gushes throw, its subscribers' streams finish, and the error goes to `failures`. A value gushed just before the throw may not be heard.
- When a source's gushes finish, its subscribers keep their streams, with the values already there, and hear the source when the next subscriber starts it afresh.
- When a mapping throws, or names no source (nil), after it has named one, the subscriber's stream finishes. Before, the subscriber was left on the last source. A mapping that ends still leaves the subscriber on the last source.
- `failures` is for one reader, and holds the newest 16 failures until they are read. A task that reads it for the life of the pond should hold the pond weakly.
- `referenceCount` counts every subscriber of the source, those still waiting for its first gush among them. Before, a subscriber was counted from the first gush.

#### Source-breaking changes

- `sourceIDs` is computed from `gushSources`, and is read as before.
- `GushSource.pendingContinuations` is computed, and `PendingContinuation` is another name for the new `Subscriber`. `GushSource.route` is public.

### Transaction isolation

- Fix: a write from another task no longer joins an open `Any?.Store` transaction. `transaction(_:)` suspends while its closure runs, and a `set` or `batch` that arrived from another task in that time was folded into the transaction: lost if it threw, and applied as part of its change set if it committed.
- A transaction now belongs to the task that runs its closure and to the tasks that inherit from it (child tasks, and any `Task { }` the closure starts). Their writes join the transaction, and a transaction they open nests in it, as before.
- A `set`, `batch` or `transaction` from any other task is held until the outermost transaction ends, whether it commits or throws, and is then applied in the order it arrived, each as a change set of its own.
- Behaviour to know: a held `set` or `batch` returns at once, so the task that made it does not read its write back until the transaction ends. A held `transaction` suspends until its turn, so a transaction's closure must not await a transaction that a detached task opens on the same store: neither would finish.
- `Dictionary.Store` has the same rules: see Transaction scopes.

### Transaction scopes

A transaction is now a scope with a list of writes of its own, where it was a level number on the store. A nested transaction that commits hands its list to the transaction it was opened inside, and one that throws drops its own list only. The outermost applies its list as one change set. `Any?.Store` and `Dictionary.Store` share the one implementation.

- Fix: `Dictionary.Store.transaction(_:)` is isolated from other tasks, by the rules above. Before, a `set` from another task joined the open transaction, and was lost if it threw.
- Fix: nested transactions that run at the same time, opened by child tasks of one transaction, each keep their own writes. Before, they shared the store's level counter, so a write could land in a sibling's level and be lost when that sibling threw, or survive its own transaction's throw.
- A task that outlives the nested transaction it was started in writes to the nearest transaction still open around it. A nested transaction that outlives the outermost one commits as a change set of its own, held if another transaction owns the store by then.
- Behaviour change: `batch(_:)` called inside a transaction now joins the transaction, on both stores: it is applied when the outermost transaction commits, and dropped if its transaction throws. Before, it was applied at once and survived a rollback.

#### Source-breaking changes

- `transactionUpdates` is removed from `Any?.Store` and `Dictionary.Store`. The pending writes belong to the scopes and are not public.
- `transactionLevel` is still there and still counts from 1 inside a transaction, but it is now computed for the calling task: how many open transactions of the store that task is inside. It is 0 for a task outside the open transaction, and two sibling nested transactions each report their own depth. Use `isInTransaction` to ask whether any transaction is open on the store.

### Typed values

- `Any?.Store.stream(_:as:)` yields the value at a route as a `T?`: the current value first, then each change, nil where there is no value or it is not a `T`. The stream is `Sendable`. The untyped `stream(_:)` is unchanged, and both can watch the same route.
- Where `T` is `Decodable`, a value that is not a `T` but has the shape of one is decoded: a dictionary with the keys of a `Codable` struct, say. `get(_:as:)` does the same for a `Decodable` type, so a `get` that used to throw a casting error for such a value now returns it.

### Swift 6

The package now builds in the Swift 6 language mode with strict concurrency checking and no warnings. `swift-tools-version` is 6.0. The platform minimums are now macOS 15 and iOS 18, where they were macOS 11 and iOS 14. One thing needs them: an actor can iterate an `AsyncSequence` without leaving its isolation, which is how `Pond` follows its source.

Values that cross into or out of a store are now `(any Sendable)?` where they were `Any?`. A store hands the same value to every subscriber, each on its own task, so only `Sendable` values are safe to store. `Optional<Any>.Store.Value` and `Optional<Any>.Pond.Value` name the type.

The library has no unsafe code: no `@unchecked Sendable`, no `nonisolated(unsafe)`, no `unsafeBitCast`. `Any?.Store` keeps its tree as `(any Sendable)?` and walks it with ordinary casts to `[String: any Sendable]` and `[(any Sendable)?]`, so every value it hands to a subscriber or a reader is one the compiler has checked. Before, it kept the tree as `Any?` and bit-cast each value back to `(any Sendable)?` on the way out. What a route reads and writes is unchanged.

#### Source-breaking changes

- `Any?.Store`: `init(_:)`, `set(_:to:)` and `BatchUpdates` take `(any Sendable)?` values. A value typed `Any`, such as a `[String: Any]`, has to be typed as `Sendable`, for example `[String: any Sendable]`.
- `Any?.Store.stream` returns `AsyncStream<(any Sendable)?>`, where it returned `AsyncStream<Any?>`. Casting an element with `as?` works as before. To use the `Any?` subscripts on an element, convert it first: `let any: Any? = element`.
- `Any?.Store.data` is `(any Sendable)?`, where it was `Any?`, and can no longer be set from outside the package. It can be read from outside the actor with `await`. To use the `Any?` subscripts on it, convert it first: `let any: Any? = await store.data`.
- `Any?.Pond.stream` yields `(any Sendable)?`. `Pond.Stream`, `Pond.Continuation` and `Pond.BufferingPolicy` changed their element type to match.
- `Any?.Pond.GushSource` is a `struct`, where it was a `class`, so that `gushSources` can be read from outside the actor.
- `Geyser` refines `Sendable`. `GushID`, `Gushes` and `GushToRouteMapping` must be `Sendable`, `Gushes.Element` is `(any Sendable)?`, and `source(of:)` takes an `Optional<Any>.Route` where it took any collection of locations.
- `Dictionary.Store` exists only where `Key` and `Value` are `Sendable`. `ValueStore` requires a `Sendable` value.
- `BidirectionalCollection.get(_:)` over `(Key, Value?)` pairs requires `Sendable` keys and values, because the error it throws carries the key.
- `CastingError` is generic over its `Sendable` value, and every one conforms to the new `CastingFailure` protocol (`from`, `to`), so `catch let error as any CastingFailure` catches them all. The `Any?` subscripts and `cast` throw `CastingError<String>` carrying a description of the value, where it was the value as `Any?`, because an `Error` must be `Sendable` and that value might not be. `Any?.Store.get` and `Dictionary.Store.get` throw `CastingError<(any Sendable)?>` carrying the value itself and, from `Any?.Store`, the `route` it was read at, in place of the `casting` case of their `Error`, which is removed. `Optional<Any>.JSONSerializationError.notValidJSONObject` carries a `String` like the first.
- The Combine bridge is removed: `publisher(for:)` on `Any?.Store`, `Any?.Pond` and `Dictionary.Store`, `AsyncSequence.publisher()`, `AsyncSequencePublisher`, and `filter(_:)` and `cast(to:)` on `Publisher`. Handing values to a Combine subscriber from a task needed an unsafe opt-out of concurrency checking. Observe with `stream(_:)`, which is an `AsyncSequence`: `for await value in await store.stream("a", "b")`. `filter(_:)` and `cast(to:)` on `AsyncSequence` are unchanged.

#### Fixes

- `Pond`: a stream that outlives its cancelled source no longer stops the process in debug builds.
- `Pond`: when the consumer of a stream leaves, the task that follows the route mapping is cancelled. Before, it ran for the life of the process and kept alive any source the mapping had switched to, so that source was never stopped.
- `AsyncSequence.cast(to:)` reports the element that failed to cast. It reported the sequence itself.
