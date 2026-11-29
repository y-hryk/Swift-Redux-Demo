//
//  StoreOrderingTests.swift
//  Swift-Redux-DemoTests
//
//  The order in which the store runs middleware, reduces actions and finishes thunks.
//

import Testing
@testable import Swift_Redux_Demo

@MainActor
private func makeStore(_ middleware: [Redux.Middleware<LogState>] = [Redux.thunkMiddleware()]) -> Redux.LocalStore<LogState> {
    Redux.LocalStore(initialState: LogState(), reducer: LogState.reducer, middleware: middleware)
}

private func sleepThenAppend(
    _ name: String,
    milliseconds: Int,
    policy: Redux.ThunkPolicy = .concurrent
) -> Redux.ThunkAction<LogState> {
    Redux.ThunkAction(policy: policy, function: { _, _ in
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return LogAction.append(name)
    }, className: "Test")
}

/// The entry of `append`, or `"thunk"` / `"other"`.
private func label(_ action: Redux.Action) -> String {
    if case LogAction.append(let entry) = action { return entry }
    return action is Redux.ThunkAction<LogState> ? "thunk" : "other"
}

/// Collects what middleware saw, in the order they saw it.
@MainActor
private final class Trace {
    var entries: [String] = []

    /// Records `name:label` and passes the action on.
    func middleware(_ name: String) -> Redux.Middleware<LogState> {
        { [weak self] _, action in
            self?.entries.append("\(name):\(label(action))")
            return action
        }
    }
}

// MARK: - Middleware chain

// Serialized: several tests depend on timing.
@Suite(.serialized)
@MainActor
struct MiddlewareChainOrderTests {

    @Test func middlewareRunsInTheOrderItIsListed() {
        let trace = Trace()
        let store = makeStore([trace.middleware("1"), trace.middleware("2"), trace.middleware("3")])

        store.dispatch(LogAction.append("a"))
        store.dispatch(LogAction.append("b"))

        #expect(trace.entries == ["1:a", "2:a", "3:a", "1:b", "2:b", "3:b"])
        #expect(store.state.log == ["a", "b"])
    }

    @Test func laterMiddlewareSeesTheActionEarlierMiddlewareReturned() {
        let trace = Trace()
        let rename: Redux.Middleware<LogState> = { _, action in
            if case LogAction.append(let entry) = action { return LogAction.append(entry.uppercased()) }
            return action
        }
        let store = makeStore([trace.middleware("before"), rename, trace.middleware("after")])

        store.dispatch(LogAction.append("a"))

        #expect(trace.entries == ["before:a", "after:A"])
        #expect(store.state.log == ["A"])
    }

    @Test func middlewareReturningNilStopsTheRestAndTheReducer() {
        let trace = Trace()
        let dropB: Redux.Middleware<LogState> = { _, action in
            if case LogAction.append("b") = action { return nil }
            return action
        }
        let store = makeStore([trace.middleware("before"), dropB, trace.middleware("after")])

        store.dispatch(LogAction.append("a"))
        store.dispatch(LogAction.append("b"))
        store.dispatch(LogAction.append("c"))

        #expect(trace.entries == ["before:a", "after:a", "before:b", "before:c", "after:c"])
        #expect(store.state.log == ["a", "c"])
    }

    @Test func middlewareSeesTheStateBeforeTheCurrentActionIsReduced() {
        var seenCounts: [Int] = []
        let countLog: Redux.Middleware<LogState> = { store, action in
            seenCounts.append(store.state.log.count)
            return action
        }
        let store = makeStore([countLog])

        store.dispatch(LogAction.append("a"))
        store.dispatch(LogAction.append("b"))

        #expect(seenCounts == [0, 1])
    }

    @Test func actionsSentFromMiddlewareAreHandledFirstInFirstOut() {
        // a sends x and y; x sends z. Each waits until the one being handled is reduced.
        let trace = Trace()
        let fanOut: Redux.Middleware<LogState> = { store, action in
            switch label(action) {
            case "a":
                store.dispatch(LogAction.append("x"))
                store.dispatch(LogAction.append("y"))
            case "x":
                store.dispatch(LogAction.append("z"))
            default:
                break
            }
            return action
        }
        let store = makeStore([fanOut, trace.middleware("seen")])

        store.dispatch(LogAction.append("a"))

        #expect(store.state.log == ["a", "x", "y", "z"])
        #expect(trace.entries == ["seen:a", "seen:x", "seen:y", "seen:z"])
    }

    @Test func plainActionAfterTheThunkMiddlewareIsStillReducedBeforeDispatchReturns() {
        let trace = Trace()
        let store = makeStore([Redux.thunkMiddleware(), trace.middleware("after")])

        store.dispatch(LogAction.append("a"))

        #expect(trace.entries == ["after:a"])
        #expect(store.state.log == ["a"])
    }
}

// MARK: - Thunks and plain actions together

// Serialized: several tests depend on timing.
@Suite(.serialized)
@MainActor
struct ThunkAndPlainOrderTests {

    @Test func plainAndAwaitedThunksInOneTaskAreReducedInDispatchOrder() async {
        let store = makeStore()

        store.dispatch(LogAction.append("1"))
        await store.dispatch(sleepThenAppend("2", milliseconds: 50))
        store.dispatch(LogAction.append("3"))
        await store.dispatch(sleepThenAppend("4", milliseconds: 10))

        #expect(store.state.log == ["1", "2", "3", "4"])
    }

    @Test func insideAThunkDispatchOrderIsTheStateOrder() async {
        let store = makeStore()
        let outer = Redux.ThunkAction<LogState>(function: { context, _ in
            context.dispatch(LogAction.append("1"))
            await context.dispatch(sleepThenAppend("2", milliseconds: 30))
            context.dispatch(LogAction.append("3"))
            return LogAction.append("4")
        }, className: "Test")

        await store.dispatch(outer)

        #expect(store.state.log == ["1", "2", "3", "4"])
    }

    @Test func thunkTypedAsActionIsNotWaitedFor() async {
        let store = makeStore()
        let fireAndForget: Redux.Action = sleepThenAppend("thunk", milliseconds: 50)

        store.dispatch(fireAndForget)
        store.dispatch(LogAction.append("plain"))
        #expect(store.state.log == ["plain"])

        try? await Task.sleep(for: .milliseconds(150))
        #expect(store.state.log == ["plain", "thunk"])
    }

    @Test func awaitWaitsOnlyForItsOwnThunkNotOneMiddlewareSent() async {
        // While `main` goes through the chain, middleware sends a slower thunk.
        var sentSide = false
        let sendSide: Redux.Middleware<LogState> = { store, action in
            if action is Redux.ThunkAction<LogState>, !sentSide {
                sentSide = true
                let side: Redux.Action = sleepThenAppend("side", milliseconds: 200)
                store.dispatch(side)
            }
            return action
        }
        let store = makeStore([sendSide, Redux.thunkMiddleware()])

        await store.dispatch(sleepThenAppend("main", milliseconds: 20))
        #expect(store.state.log == ["main"])

        try? await Task.sleep(for: .milliseconds(300))
        #expect(store.state.log == ["main", "side"])
    }

    @Test func thunkResultGoesThroughTheWholeChainAgain() async {
        let trace = Trace()
        let store = makeStore([trace.middleware("before"), Redux.thunkMiddleware(), trace.middleware("after")])

        await store.dispatch(sleepThenAppend("result", milliseconds: 10))

        #expect(trace.entries == ["before:thunk", "before:result", "after:result"])
    }

    @Test func serialOrderHoldsWithTheDelayMiddleware() async {
        let store = makeStore([Redux.debugDelayRequestMiddleware(delay: .milliseconds(30)), Redux.thunkMiddleware()])
        let policy = Redux.ThunkPolicy.serial(id: "queue")

        // Slowest first: without serial they would finish as 3, 2, 1.
        let tasks = [
            Task { await store.dispatch(sleepThenAppend("1", milliseconds: 120, policy: policy)) },
            Task { await store.dispatch(sleepThenAppend("2", milliseconds: 60, policy: policy)) },
            Task { await store.dispatch(sleepThenAppend("3", milliseconds: 0, policy: policy)) },
        ]
        for task in tasks { await task.value }

        #expect(store.state.log == ["1", "2", "3"])
    }
}
