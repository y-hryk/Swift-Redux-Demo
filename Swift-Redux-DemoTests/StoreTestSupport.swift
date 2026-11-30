//
//  StoreTestSupport.swift
//  Swift-Redux-DemoTests
//

@testable import Swift_Redux_Demo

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
func makeLogStore(
    _ middleware: [Redux.Middleware<LogState>] = [Redux.thunkMiddleware()]
) -> Redux.LocalStore<LogState> {
    Redux.LocalStore(initialState: LogState(), reducer: LogState.reducer, middleware: middleware)
}

/// A thunk that waits, then returns `append(name)`.
func appendThunk(
    _ name: String,
    milliseconds: Int = 10,
    policy: Redux.ThunkPolicy = .concurrent
) -> Redux.ThunkAction<LogState> {
    Redux.ThunkAction(policy: policy, function: { _ in
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return LogAction.append(name)
    }, className: "Test")
}
