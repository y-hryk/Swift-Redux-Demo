//
//  ThunkMiddlewareTests.swift
//  Swift-Redux-DemoTests
//

import Foundation
import Testing
@testable import Swift_Redux_Demo

@MainActor
private func makeStore(_ middleware: [Redux.Middleware<LogState>]) -> Redux.LocalStore<LogState> {
    Redux.LocalStore(initialState: LogState(), reducer: LogState.reducer, middleware: middleware)
}

private func appendThunk(_ name: String, milliseconds: Int = 10) -> Redux.ThunkAction<LogState> {
    Redux.ThunkAction(function: { _, _ in
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return LogAction.append(name)
    }, className: "Test")
}

/// Records the kind of every action it sees, then passes it on.
@MainActor
private final class Seen {
    private(set) var kinds: [String] = []
    var middleware: Redux.Middleware<LogState> {
        { [weak self] _, action in
            self?.kinds.append(action is Redux.ThunkAction<LogState> ? "thunk" : "plain")
            return action
        }
    }
}

// Serialized: several tests depend on timing.
@Suite(.serialized)
@MainActor
struct ThunkMiddlewareTests {

    @Test func thunksDoNotRunWithoutTheThunkMiddleware() async {
        let store = makeStore([])
        await store.dispatch(appendThunk("ran"))
        #expect(store.state.log.isEmpty)
    }

    @Test func middlewareBeforeTheThunkMiddlewareSeesThunks() async {
        let before = Seen()
        let after = Seen()
        let store = makeStore([before.middleware, Redux.thunkMiddleware(), after.middleware])

        await store.dispatch(appendThunk("a"))

        // The thunk, then the action it returned.
        #expect(before.kinds == ["thunk", "plain"])
        #expect(after.kinds == ["plain"])
        #expect(store.state.log == ["a"])
    }

    @Test func middlewareCanStopAThunk() async {
        let blockThunks: Redux.Middleware<LogState> = { _, action in
            action is Redux.ThunkAction<LogState> ? nil : action
        }
        let store = makeStore([blockThunks, Redux.thunkMiddleware()])

        await store.dispatch(appendThunk("ran"))
        #expect(store.state.log.isEmpty)
    }

    @Test func awaitingADispatchWaitsForTheThunkTheMiddlewareStarted() async {
        let store = makeStore([Redux.thunkMiddleware()])
        await store.dispatch(appendThunk("slow", milliseconds: 100))
        #expect(store.state.log == ["slow"])
    }

    @Test func thunkReturnedByAThunkAlsoGoesThroughTheMiddleware() async {
        let seen = Seen()
        let store = makeStore([seen.middleware, Redux.thunkMiddleware()])
        let outer = Redux.ThunkAction<LogState>(function: { _, _ in appendThunk("inner") }, className: "Test")

        await store.dispatch(outer)

        #expect(seen.kinds == ["thunk", "thunk", "plain"])
        #expect(store.state.log == ["inner"])
    }

    @Test func delayMiddlewareWaitsBeforeTheThunkRuns() async {
        let store = makeStore([Redux.debugDelayRequestMiddleware(delay: .milliseconds(200)), Redux.thunkMiddleware()])

        let task = Task { await store.dispatch(appendThunk("delayed", milliseconds: 0)) }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(store.state.log.isEmpty)

        // Plain actions are not held up by the delay.
        store.dispatch(LogAction.append("plain"))
        #expect(store.state.log == ["plain"])

        await task.value
        #expect(store.state.log == ["plain", "delayed"])
    }

    @Test func thunkCancelledDuringTheDelayDoesNotRun() async {
        let recorder = Recorder()
        let store = makeStore([Redux.debugDelayRequestMiddleware(delay: .milliseconds(200)), Redux.thunkMiddleware()])
        let policy = Redux.ThunkPolicy.cancelInFlight(id: "load")
        let recordingThunk = { (name: String) in
            Redux.ThunkAction<LogState>(policy: policy, function: { _, _ in
                await recorder.record(name)
                return LogAction.append(name)
            }, className: "Test")
        }

        let first = Task { await store.dispatch(recordingThunk("first")) }
        try? await Task.sleep(for: .milliseconds(50))
        await store.dispatch(recordingThunk("second"))
        await first.value

        // The first body never ran, so no request was made for it.
        #expect(await recorder.entries == ["second"])
        #expect(store.state.log == ["second"])
    }

    @Test func wrappedKeepsTheIdentityAndPolicy() {
        let thunk = Redux.ThunkAction<LogState>(policy: .serial(id: "queue"), function: { _, _ in nil }, className: "Test")
        let wrapped = thunk.wrapped { context, action, body in await body(context, action) }
        #expect(wrapped.id == thunk.id)
        #expect(wrapped.policy == thunk.policy)
        #expect(wrapped.caller() == thunk.caller())
    }

    @Test func defaultBuilderRunsThunks() async {
        let store = LocalStoreBuilder.create(initialState: LogState(), reducer: LogState.reducer)
            .withMiddleware(Redux.thunkMiddleware())
            .build()
        await store.dispatch(appendThunk("ran"))
        #expect(store.state.log == ["ran"])
    }
}
