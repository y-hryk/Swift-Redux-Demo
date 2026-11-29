//
//  Swift_Redux_DemoTests.swift
//  Swift-Redux-DemoTests
//
//  Created by h.yamaguchi on 2024/12/31.
//

import Testing
@testable import Swift_Redux_Demo

// MARK: - Test fixtures

struct LogState: Redux.State {
    var log: [String] = []

    static let reducer: Redux.Reducer<Self> = { state, action in
        var state = state
        if case LogAction.append(let entry) = action {
            state.log.append(entry)
        }
        return state
    }

    static func preview() -> Self { LogState() }
}

enum LogAction: Redux.Action {
    case append(String)
    case appendTwice(String)
}

/// Records things from any task, e.g. inside a thunk or a middleware.
actor Recorder {
    private(set) var entries: [String] = []
    func record(_ entry: String) { entries.append(entry) }
}

@MainActor
private func makeStore(middleware: [Redux.Middleware<LogState>] = [Redux.thunkMiddleware()]) -> Redux.LocalStore<LogState> {
    Redux.LocalStore(initialState: LogState(), reducer: LogState.reducer, middleware: middleware)
}

/// A thunk that waits, then returns `append(name)`.
private func thunk(
    _ name: String,
    milliseconds: Int,
    policy: Redux.ThunkPolicy = .concurrent
) -> Redux.ThunkAction<LogState> {
    Redux.ThunkAction(policy: policy, function: { _, _ in
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return LogAction.append(name)
    }, className: "Test")
}

// MARK: - Plain actions

// Serialized: several tests depend on timing.
@Suite(.serialized)
@MainActor
struct PlainActionOrderingTests {

    @Test func plainActionsFromSeparateTasksAreReducedInDispatchOrder() async {
        let store = makeStore()

        // Like a TextField: each keystroke dispatches from its own Task.
        var tasks: [Task<Void, Never>] = []
        for i in 0..<2000 {
            tasks.append(Task { store.dispatch(LogAction.append("\(i)")) })
        }
        for task in tasks { await task.value }

        #expect(store.state.log == (0..<2000).map { "\($0)" })
    }

    @Test func plainActionIsReducedBeforeDispatchReturns() async {
        let store = makeStore()

        store.dispatch(LogAction.append("a"))
        #expect(store.state.log == ["a"])

        store.dispatch(LogAction.append("b"))
        #expect(store.state.log == ["a", "b"])
    }

    @Test func actionSentFromMiddlewareIsReducedRightAfterTheCurrentOne() async {
        // Middleware turns `appendTwice(x)` into `append(x)` and sends one more `append(x-again)`.
        let middleware: Redux.Middleware<LogState> = { store, action in
            if case LogAction.appendTwice(let entry) = action {
                store.dispatch(LogAction.append("\(entry)-again"))
                return LogAction.append(entry)
            }
            return action
        }
        let store = makeStore(middleware: [middleware])

        store.dispatch(LogAction.appendTwice("a"))
        store.dispatch(LogAction.append("b"))

        #expect(store.state.log == ["a", "a-again", "b"])
    }
}

// MARK: - Thunks

// Serialized: several tests depend on timing.
@Suite(.serialized)
@MainActor
struct ThunkTests {

    @Test func thunksInOneTaskAreReducedInOrder() async {
        let store = makeStore()

        await store.dispatch(thunk("A", milliseconds: 150))
        #expect(store.state.log == ["A"])
        await store.dispatch(thunk("B", milliseconds: 10))
        await store.dispatch(thunk("C", milliseconds: 80))

        #expect(store.state.log == ["A", "B", "C"])
    }

    @Test func concurrentThunksFromTwoTasksAreReducedAsTheyFinish() async {
        let store = makeStore()

        // Task1: A 300ms → B 100ms → C 100ms (done at 300, 400, 500)
        // Task2: D 200ms → E  50ms → F 100ms (done at 200, 250, 350)
        let task1 = Task {
            await store.dispatch(thunk("A", milliseconds: 300))
            await store.dispatch(thunk("B", milliseconds: 100))
            await store.dispatch(thunk("C", milliseconds: 100))
        }
        let task2 = Task {
            await store.dispatch(thunk("D", milliseconds: 200))
            await store.dispatch(thunk("E", milliseconds: 50))
            await store.dispatch(thunk("F", milliseconds: 100))
        }
        await task1.value
        await task2.value

        #expect(store.state.log == ["D", "E", "A", "F", "B", "C"])
    }

    @Test func actionsDispatchedInsideAThunkAreReducedImmediately() async {
        let store = makeStore()
        let recorder = Recorder()

        let thunkWithProgress = Redux.ThunkAction<LogState>(function: { store, _ in
            store.dispatch(LogAction.append("start"))
            await recorder.record("dispatched start")
            try? await Task.sleep(for: .milliseconds(100))
            store.dispatch(LogAction.append("progress"))
            return LogAction.append("done")
        }, className: "Test")

        let task = Task { await store.dispatch(thunkWithProgress) }
        try? await Task.sleep(for: .milliseconds(50))
        // Halfway through the thunk, "start" is already in the state.
        #expect(store.state.log == ["start"])
        #expect(await recorder.entries == ["dispatched start"])

        await task.value
        #expect(store.state.log == ["start", "progress", "done"])
    }

    @Test func thunkReturningAThunkRunsIt() async {
        let store = makeStore()

        let outer = Redux.ThunkAction<LogState>(function: { _, _ in
            thunk("inner", milliseconds: 10)
        }, className: "Test")

        await store.dispatch(outer)
        #expect(store.state.log == ["inner"])
    }

    @Test func cancelInFlightKeepsOnlyTheLatestResult() async {
        let store = makeStore()
        let policy = Redux.ThunkPolicy.cancelInFlight(id: "check")

        let first = Task { await store.dispatch(thunk("first", milliseconds: 300, policy: policy)) }
        try? await Task.sleep(for: .milliseconds(20))
        let second = Task { await store.dispatch(thunk("second", milliseconds: 300, policy: policy)) }
        try? await Task.sleep(for: .milliseconds(20))
        let third = Task { await store.dispatch(thunk("third", milliseconds: 100, policy: policy)) }

        await first.value
        await second.value
        await third.value

        #expect(store.state.log == ["third"])
    }

    @Test func cancelledThunkCannotDispatchAnymore() async {
        let store = makeStore()
        let policy = Redux.ThunkPolicy.cancelInFlight(id: "check")
        // Like a request that fails with a cancellation error and reports it before returning.
        let reportsOnFailure = Redux.ThunkAction<LogState>(policy: policy, function: { store, _ in
            store.dispatch(LogAction.append("started"))
            do {
                try await Task.sleep(for: .milliseconds(300))
                return LogAction.append("finished")
            } catch {
                store.dispatch(LogAction.append("error"))
                await store.dispatch(thunk("nested", milliseconds: 0))
                return LogAction.append("failed")
            }
        }, className: "Test")

        let first = Task { await store.dispatch(reportsOnFailure) }
        try? await Task.sleep(for: .milliseconds(20))
        await store.dispatch(thunk("second", milliseconds: 10, policy: policy))
        await first.value

        #expect(store.state.log == ["started", "second"])
    }

    @Test func cancelInFlightOnlyAffectsTheSameID() async {
        let store = makeStore()

        let a = Task { await store.dispatch(thunk("a", milliseconds: 100, policy: .cancelInFlight(id: "a"))) }
        let b = Task { await store.dispatch(thunk("b", milliseconds: 50, policy: .cancelInFlight(id: "b"))) }
        await a.value
        await b.value

        #expect(store.state.log == ["b", "a"])
    }

    @Test func serialThunksRunOneAtATimeInDispatchOrder() async {
        let store = makeStore()
        let policy = Redux.ThunkPolicy.serial(id: "queue")

        // Slowest first: concurrent would reduce them as 3, 2, 1.
        let tasks = [
            Task { await store.dispatch(thunk("1", milliseconds: 200, policy: policy)) },
            Task { await store.dispatch(thunk("2", milliseconds: 100, policy: policy)) },
            Task { await store.dispatch(thunk("3", milliseconds: 10, policy: policy)) },
        ]
        for task in tasks { await task.value }

        #expect(store.state.log == ["1", "2", "3"])
    }

    @Test func serialDoesNotBlockOtherThunks() async {
        let store = makeStore()

        let serial = Task { await store.dispatch(thunk("serial", milliseconds: 200, policy: .serial(id: "queue"))) }
        try? await Task.sleep(for: .milliseconds(20))
        await store.dispatch(thunk("concurrent", milliseconds: 10))
        store.dispatch(LogAction.append("plain"))

        #expect(store.state.log == ["concurrent", "plain"])
        await serial.value
        #expect(store.state.log == ["concurrent", "plain", "serial"])
    }

    @Test func releasingTheStoreCancelsRunningThunks() async {
        let recorder = Recorder()
        var store: Redux.LocalStore<LogState>? = makeStore()

        // Typed as Redux.Action, so dispatch starts the thunk without waiting for it.
        let longThunk: Redux.Action = Redux.ThunkAction<LogState>(function: { _, _ in
            do {
                try await Task.sleep(for: .milliseconds(300))
                await recorder.record("finished")
            } catch {
                await recorder.record("cancelled")
            }
            return nil
        }, className: "Test")
        store?.dispatch(longThunk)

        try? await Task.sleep(for: .milliseconds(20))
        store = nil
        try? await Task.sleep(for: .milliseconds(100))

        #expect(await recorder.entries == ["cancelled"])
    }

    @Test func stubStoreDoesNotRunThunks() async {
        let recorder = Recorder()
        let store = LocalStoreBuilder.create(initialState: LogState(), type: .stub).build()

        await store.dispatch(Redux.ThunkAction<LogState>(function: { _, _ in
            await recorder.record("ran")
            return LogAction.append("ran")
        }, className: "Test"))

        #expect(await recorder.entries.isEmpty)
        #expect(store.state.log.isEmpty)
    }
}
