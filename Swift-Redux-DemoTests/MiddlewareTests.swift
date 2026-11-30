//
//  MiddlewareTests.swift
//  Swift-Redux-DemoTests
//

import Foundation
import Testing
@testable import Swift_Redux_Demo

// MARK: - Fixtures

/// A local state that records every action its reducer receives.
struct ActionLogState: Redux.State {
    var receivedActions: [String] = []

    static let reducer: Redux.Reducer<Self> = { state, action in
        var state = state
        state.receivedActions.append(String(describing: action))
        return state
    }

    static func preview() -> Self { ActionLogState() }
}

enum LocalOnlyAction: Redux.Action {
    case ping
}

/// A local store built like a screen's (`.normal`, so with the real default middleware),
/// but wired to its own GlobalStore instead of the app-wide `globalStore`.
@MainActor
private struct Harness {
    let globalStore: Redux.GlobalStore
    let localStore: Redux.LocalStore<ActionLogState>

    init(initialGlobalState: ApplicationState = ApplicationState()) {
        globalStore = Redux.GlobalStore(initialState: initialGlobalState, reducer: ApplicationState.reducer)
        localStore = LocalStoreBuilder
            .create(initialState: ActionLogState(), type: .normal, globalStore: globalStore)
            .build()
    }

    var global: ApplicationState { globalStore.state }
    var localActions: [String] { localStore.state.receivedActions }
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

// MARK: - Tests

// Serialized, nested suites included: several tests depend on timing.
@Suite(.serialized)
struct MiddlewareTests {

    @Suite
    @MainActor
    struct ThunkMiddleware {

        struct ThunkStartTestCase: TestCase {
            let purpose: String
            let makeMiddleware: @MainActor @Sendable () -> [Redux.Middleware<LogState>]
            /// The log when `await dispatch(thunk)` returns.
            let expected: [String]
        }

        @Test("Thunk は thunkMiddleware に届いたときだけ実行される", arguments: [
            ThunkStartTestCase(
                purpose: "thunkMiddleware があると実行され、await は Thunk が終わるまで待つ",
                makeMiddleware: { [Redux.thunkMiddleware()] },
                expected: ["thunk"]
            ),
            ThunkStartTestCase(
                purpose: "thunkMiddleware がないと実行されない",
                makeMiddleware: { [] },
                expected: []
            ),
            ThunkStartTestCase(
                purpose: "前の Middleware が Thunk を止めると実行されない",
                makeMiddleware: {
                    [{ _, action in action is Redux.ThunkAction<LogState> ? nil : action }, Redux.thunkMiddleware()]
                },
                expected: []
            ),
        ])
        func thunkRunsOnlyWhenItReachesTheThunkMiddleware(testCase: ThunkStartTestCase) async {
            let store = makeLogStore(testCase.makeMiddleware())

            await store.dispatch(appendThunk("thunk", milliseconds: 100))

            #expect(store.state.log == testCase.expected)
        }

        struct SeenActionsTestCase: TestCase {
            struct Expected: Equatable {
                let before: [String]
                let after: [String]
                let log: [String]
            }

            let purpose: String
            let thunk: Redux.ThunkAction<LogState>
            let expected: Expected
        }

        @Test("thunkMiddleware の前には Thunk と普通の Action、後ろには普通の Action だけが届く", arguments: [
            SeenActionsTestCase(
                purpose: "Thunk が普通の Action を返すと、その Action も先頭の Middleware から通る",
                thunk: appendThunk("a"),
                expected: .init(before: ["thunk", "plain"], after: ["plain"], log: ["a"])
            ),
            SeenActionsTestCase(
                purpose: "Thunk が Thunk を返すと、その Thunk も先頭の Middleware から通る",
                thunk: Redux.ThunkAction(function: { _ in appendThunk("inner") }, className: "Test"),
                expected: .init(before: ["thunk", "thunk", "plain"], after: ["plain"], log: ["inner"])
            ),
        ])
        func middlewareAroundTheThunkMiddlewareSeesDifferentActions(testCase: SeenActionsTestCase) async {
            let before = Seen()
            let after = Seen()
            let store = makeLogStore([before.middleware, Redux.thunkMiddleware(), after.middleware])

            await store.dispatch(testCase.thunk)

            #expect(before.kinds == testCase.expected.before)
            #expect(after.kinds == testCase.expected.after)
            #expect(store.state.log == testCase.expected.log)
        }
    }

    /// Includes `ThunkAction.wrapped(_:)`, which the delay is built on.
    @Suite
    @MainActor
    struct DebugDelayRequestMiddleware {

        @Test("遅延の間は Thunk が実行されず、普通の Action は待たずに反映される")
        func delayMiddlewareWaitsBeforeTheThunkRuns() async {
            let store = makeLogStore([Redux.debugDelayRequestMiddleware(delay: .milliseconds(200)), Redux.thunkMiddleware()])

            let task = Task { await store.dispatch(appendThunk("delayed", milliseconds: 0)) }
            try? await Task.sleep(for: .milliseconds(100))
            #expect(store.state.log.isEmpty)

            // Plain actions are not held up by the delay.
            store.dispatch(LogAction.append("plain"))
            #expect(store.state.log == ["plain"])

            await task.value
            #expect(store.state.log == ["plain", "delayed"])
        }

        @Test("遅延の間にキャンセルされた Thunk の本体は実行されない")
        func thunkCancelledDuringTheDelayDoesNotRun() async {
            let recorder = Recorder()
            let store = makeLogStore([Redux.debugDelayRequestMiddleware(delay: .milliseconds(200)), Redux.thunkMiddleware()])
            let policy = Redux.ThunkPolicy.cancelInFlight(id: "load")
            let recordingThunk = { (name: String) in
                Redux.ThunkAction<LogState>(policy: policy, function: { _ in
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

        @Test("遅延を入れても、serial の Thunk は dispatch した順に反映される")
        func serialOrderHoldsWithTheDelayMiddleware() async {
            let store = makeLogStore([Redux.debugDelayRequestMiddleware(delay: .milliseconds(30)), Redux.thunkMiddleware()])
            let policy = Redux.ThunkPolicy.serial(id: "queue")

            // Slowest first: without serial they would finish as 3, 2, 1.
            let tasks = [
                Task { await store.dispatch(appendThunk("1", milliseconds: 120, policy: policy)) },
                Task { await store.dispatch(appendThunk("2", milliseconds: 60, policy: policy)) },
                Task { await store.dispatch(appendThunk("3", milliseconds: 0, policy: policy)) },
            ]
            for task in tasks { await task.value }

            #expect(store.state.log == ["1", "2", "3"])
        }

        @Test("wrapped で本体を包んでも、id・policy・caller は変わらない")
        func wrappedKeepsTheIdentityAndPolicy() {
            let thunk = Redux.ThunkAction<LogState>(policy: .serial(id: "queue"), function: { _ in nil }, className: "Test")
            let wrapped = thunk.wrapped { context, body in await body(context) }
            #expect(wrapped.id == thunk.id)
            #expect(wrapped.policy == thunk.policy)
            #expect(wrapped.caller == thunk.caller)
        }
    }

    @Suite
    @MainActor
    struct GlobalActionMiddleware {

        struct ForwardingTestCase: TestCase {
            struct Expected {
                let global: ApplicationState
                let localActions: [String]
            }

            let purpose: String
            let action: Redux.Action
            let expected: Expected
        }

        @Test("Action の種類によって、反映される Store が決まる", arguments: [
            ForwardingTestCase(
                purpose: "GlobalAction は GlobalStore だけに反映される",
                action: ToastStateAction.didReceiveToast(Toast(style: .success, message: "hello")),
                expected: .init(
                    global: {
                        var state = ApplicationState()
                        state.toastState.toast = Toast(style: .success, message: "hello")
                        return state
                    }(),
                    localActions: []
                )
            ),
            ForwardingTestCase(
                purpose: "それ以外の Action は LocalStore だけに反映される",
                action: LocalOnlyAction.ping,
                expected: .init(global: ApplicationState(), localActions: ["ping"])
            ),
        ])
        func actionGoesToOneStoreOnly(testCase: ForwardingTestCase) {
            let harness = Harness()

            harness.localStore.dispatch(testCase.action)

            #expect(harness.global == testCase.expected.global)
            #expect(harness.localActions == testCase.expected.localActions)
        }

        @Test("Thunk が返した GlobalAction も、GlobalStore だけに反映される")
        func globalActionReturnedByAThunkIsForwarded() async {
            let harness = Harness()

            await harness.localStore.dispatch(Redux.ThunkAction<ActionLogState>(function: { _ in
                ApplicationAction.startScreenChanged(startScreen: .signedIn)
            }, className: "Test"))

            #expect(harness.global.startScreen == .signedIn)
            #expect(harness.localActions.isEmpty)
        }
    }

    @Suite
    @MainActor
    struct ErrorToastMiddleware {

        struct ErrorToastTestCase: TestCase {
            let purpose: String
            let action: Redux.Action
            let expected: Toast?
        }

        @Test("Action に応じたエラートーストが表示される", arguments: [
            ErrorToastTestCase(
                purpose: "ApplicationError なら、タイトルとメッセージが表示される",
                action: ApplicationAction.errorReceived(NetworkError.badRequest(code: 400, message: "sample error")),
                expected: Toast(style: .error, title: "StatusCode 400", message: "sample error")
            ),
            ErrorToastTestCase(
                purpose: "それ以外のエラーなら、localizedDescription が表示される",
                action: ApplicationAction.errorReceived(URLError(.timedOut)),
                expected: Toast(style: .error, message: URLError(.timedOut).localizedDescription)
            ),
            ErrorToastTestCase(
                purpose: "エラー以外の Action なら、トーストは表示されない",
                action: ApplicationAction.startScreenChanged(startScreen: .signedIn),
                expected: nil
            ),
        ])
        func toastMatchesTheAction(testCase: ErrorToastTestCase) {
            let harness = Harness()

            harness.localStore.dispatch(testCase.action)

            #expect(harness.global.toastState.toast == testCase.expected)
        }

        @Test("Thunk が返したエラーでも、トーストが表示される")
        func errorReturnedByAThunkShowsAToast() async {
            let harness = Harness()

            await harness.localStore.dispatch(Redux.ThunkAction<ActionLogState>(function: { _ in
                ApplicationAction.errorReceived(NetworkError.server(code: 500))
            }, className: "Test"))

            #expect(harness.global.toastState.toast?.title == "StatusCode 500")
        }
    }

    @Suite
    @MainActor
    struct WebApiErrorHandleMiddleware {

        struct WebApiErrorTestCase: TestCase {
            struct Expected {
                let startScreen: StartScreen
                let startsSignOut: Bool
                let toastTitle: String
            }

            let purpose: String
            let error: NetworkError
            let expected: Expected
        }

        @Test("サインイン中に受け取った API のエラーに応じて処理が変わる", arguments: [
            WebApiErrorTestCase(
                purpose: "401 なら、サインアウトを始めてトーストを表示する",
                error: .unauthorized,
                expected: .init(startScreen: .signedIn, startsSignOut: true, toastTitle: "StatusCode 401")
            ),
            WebApiErrorTestCase(
                purpose: "503 なら、メンテナンス画面に切り替えてトーストを表示する",
                error: .serviceUnavailable,
                expected: .init(startScreen: .maintenance, startsSignOut: false, toastTitle: "StatusCode 503")
            ),
            WebApiErrorTestCase(
                purpose: "それ以外（400）なら、トーストだけを表示する",
                error: .badRequest(code: 400, message: "x"),
                expected: .init(startScreen: .signedIn, startsSignOut: false, toastTitle: "StatusCode 400")
            ),
        ])
        func webApiErrorIsHandledByItsKind(testCase: WebApiErrorTestCase) {
            var initial = ApplicationState()
            initial.startScreen = .signedIn
            let harness = Harness(initialGlobalState: initial)

            harness.localStore.dispatch(ApplicationAction.errorReceived(testCase.error))

            #expect(harness.global.startScreen == testCase.expected.startScreen)
            #expect(harness.global.authenticationState.shouldLogoutTriger == testCase.expected.startsSignOut)
            #expect(harness.global.toastState.toast?.title == testCase.expected.toastTitle)
        }

        @Test("Thunk が返した 401 でも、サインアウトが始まる")
        func unauthorizedFromAThunkStartsSignOut() async {
            let harness = Harness()

            await harness.localStore.dispatch(Redux.ThunkAction<ActionLogState>(function: { _ in
                ApplicationAction.errorReceived(NetworkError.unauthorized)
            }, className: "Test"))

            #expect(harness.global.authenticationState.shouldLogoutTriger)
        }
    }
}
