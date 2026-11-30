//
//  LocalStoreTests.swift
//  Swift-Redux-DemoTests
//

import Testing
@testable import Swift_Redux_Demo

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

// Serialized, nested suites included: several tests depend on timing.
@Suite(.serialized)
struct LocalStoreTests {

    @Suite
    @MainActor
    struct PlainActions {

        @Test("別々の Task から dispatch した普通の Action も、dispatch した順に反映される")
        func plainActionsFromSeparateTasksAreReducedInDispatchOrder() async {
            let store = makeLogStore()

            // Like a TextField: each keystroke dispatches from its own Task.
            var tasks: [Task<Void, Never>] = []
            for i in 0..<2000 {
                tasks.append(Task { store.dispatch(LogAction.append("\(i)")) })
            }
            for task in tasks { await task.value }

            #expect(store.state.log == (0..<2000).map { "\($0)" })
        }

        @Test("普通の Action は、dispatch から戻る前に反映される")
        func plainActionIsReducedBeforeDispatchReturns() async {
            let store = makeLogStore()

            store.dispatch(LogAction.append("a"))
            #expect(store.state.log == ["a"])

            store.dispatch(LogAction.append("b"))
            #expect(store.state.log == ["a", "b"])
        }

        @Test("Middleware から送った Action は、処理中の Action の直後に反映される")
        func actionSentFromMiddlewareIsReducedRightAfterTheCurrentOne() async {
            // Middleware turns `appendTwice(x)` into `append(x)` and sends one more `append(x-again)`.
            let middleware: Redux.Middleware<LogState> = { store, action in
                if case LogAction.appendTwice(let entry) = action {
                    store.dispatch(LogAction.append("\(entry)-again"))
                    return LogAction.append(entry)
                }
                return action
            }
            let store = makeLogStore([middleware])

            store.dispatch(LogAction.appendTwice("a"))
            store.dispatch(LogAction.append("b"))

            #expect(store.state.log == ["a", "a-again", "b"])
        }
    }

    @Suite
    @MainActor
    struct MiddlewareChain {

        @Test("Middleware は、並べた順に実行される")
        func middlewareRunsInTheOrderItIsListed() {
            let trace = Trace()
            let store = makeLogStore([trace.middleware("1"), trace.middleware("2"), trace.middleware("3")])

            store.dispatch(LogAction.append("a"))
            store.dispatch(LogAction.append("b"))

            #expect(trace.entries == ["1:a", "2:a", "3:a", "1:b", "2:b", "3:b"])
            #expect(store.state.log == ["a", "b"])
        }

        struct MiddlewareResultTestCase: TestCase {
            struct Expected: Equatable {
                let trace: [String]
                let log: [String]
            }

            let purpose: String
            let entries: [String]
            /// What the middleware in the middle turns each entry into; `nil` stops the action.
            let transform: @Sendable (String) -> String?
            let expected: Expected
        }

        @Test("Middleware の戻り値によって、後ろの Middleware と Reducer に届く Action が決まる", arguments: [
            MiddlewareResultTestCase(
                purpose: "Action を差し替えると、後ろの Middleware と Reducer には差し替え後の Action が届く",
                entries: ["a"],
                transform: { $0.uppercased() },
                expected: .init(trace: ["before:a", "after:A"], log: ["A"])
            ),
            MiddlewareResultTestCase(
                purpose: "nil を返すと後ろの Middleware と Reducer に届かず、次の Action は通常どおり処理される",
                entries: ["a", "b", "c"],
                transform: { $0 == "b" ? nil : $0 },
                expected: .init(trace: ["before:a", "after:a", "before:b", "before:c", "after:c"], log: ["a", "c"])
            ),
        ])
        func middlewareResultDecidesWhatIsPassedOn(testCase: MiddlewareResultTestCase) {
            let trace = Trace()
            let middle: Redux.Middleware<LogState> = { _, action in
                testCase.transform(label(action)).map { LogAction.append($0) }
            }
            let store = makeLogStore([trace.middleware("before"), middle, trace.middleware("after")])

            for entry in testCase.entries {
                store.dispatch(LogAction.append(entry))
            }

            #expect(trace.entries == testCase.expected.trace)
            #expect(store.state.log == testCase.expected.log)
        }

        @Test("Middleware から見える State は、処理中の Action を反映する前のもの")
        func middlewareSeesTheStateBeforeTheCurrentActionIsReduced() {
            var seenCounts: [Int] = []
            let countLog: Redux.Middleware<LogState> = { store, action in
                seenCounts.append(store.state.log.count)
                return action
            }
            let store = makeLogStore([countLog])

            store.dispatch(LogAction.append("a"))
            store.dispatch(LogAction.append("b"))

            #expect(seenCounts == [0, 1])
        }

        @Test("Middleware から送った複数の Action は、送った順に処理される")
        func actionsSentFromMiddlewareAreHandledFirstInFirstOut() {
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
            let store = makeLogStore([fanOut, trace.middleware("seen")])

            store.dispatch(LogAction.append("a"))

            #expect(store.state.log == ["a", "x", "y", "z"])
            #expect(trace.entries == ["seen:a", "seen:x", "seen:y", "seen:z"])
        }

        @Test("thunkMiddleware の後ろに Middleware があっても、普通の Action は dispatch から戻る前に反映される")
        func plainActionAfterTheThunkMiddlewareIsStillReducedBeforeDispatchReturns() {
            let trace = Trace()
            let store = makeLogStore([Redux.thunkMiddleware(), trace.middleware("after")])

            store.dispatch(LogAction.append("a"))

            #expect(trace.entries == ["after:a"])
            #expect(store.state.log == ["a"])
        }
    }

    @Suite
    @MainActor
    struct Thunks {

        @Test("2 つの Task から並行に実行した Thunk は、終わった順に反映される")
        func concurrentThunksFromTwoTasksAreReducedAsTheyFinish() async {
            let store = makeLogStore()

            // Task1: A 300ms → B 100ms → C 100ms (done at 300, 400, 500)
            // Task2: D 200ms → E  50ms → F 100ms (done at 200, 250, 350)
            let task1 = Task {
                await store.dispatch(appendThunk("A", milliseconds: 300))
                await store.dispatch(appendThunk("B", milliseconds: 100))
                await store.dispatch(appendThunk("C", milliseconds: 100))
            }
            let task2 = Task {
                await store.dispatch(appendThunk("D", milliseconds: 200))
                await store.dispatch(appendThunk("E", milliseconds: 50))
                await store.dispatch(appendThunk("F", milliseconds: 100))
            }
            await task1.value
            await task2.value

            #expect(store.state.log == ["D", "E", "A", "F", "B", "C"])
        }

        @Test("Thunk の中で dispatch した Action は、Thunk の終了を待たずに反映される")
        func actionsDispatchedInsideAThunkAreReducedImmediately() async {
            let store = makeLogStore()
            let recorder = Recorder()

            let thunkWithProgress = Redux.ThunkAction<LogState>(function: { store in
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

        @Test("Thunk が返した Thunk も実行される")
        func thunkReturningAThunkRunsIt() async {
            let store = makeLogStore()

            let outer = Redux.ThunkAction<LogState>(function: { _ in
                appendThunk("inner", milliseconds: 10)
            }, className: "Test")

            await store.dispatch(outer)
            #expect(store.state.log == ["inner"])
        }

        struct ThunkPolicyTestCase: TestCase {
            struct Thunk {
                let name: String
                let milliseconds: Int
                let policy: Redux.ThunkPolicy
            }

            let purpose: String
            /// Dispatched in this order, 20ms apart, without waiting for the previous one.
            let thunks: [Thunk]
            let expected: [String]
        }

        @Test("ThunkPolicy に従って、重なった Thunk の結果が反映される", arguments: [
            ThunkPolicyTestCase(
                purpose: "cancelInFlight：同じ id なら、最後の Thunk の結果だけが反映される",
                thunks: [
                    .init(name: "first", milliseconds: 300, policy: .cancelInFlight(id: "check")),
                    .init(name: "second", milliseconds: 300, policy: .cancelInFlight(id: "check")),
                    .init(name: "third", milliseconds: 100, policy: .cancelInFlight(id: "check")),
                ],
                expected: ["third"]
            ),
            ThunkPolicyTestCase(
                purpose: "cancelInFlight：id が違えばキャンセルされず、終わった順に反映される",
                thunks: [
                    .init(name: "a", milliseconds: 200, policy: .cancelInFlight(id: "a")),
                    .init(name: "b", milliseconds: 50, policy: .cancelInFlight(id: "b")),
                ],
                expected: ["b", "a"]
            ),
            // Slowest first: concurrent would reduce them as 3, 2, 1.
            ThunkPolicyTestCase(
                purpose: "serial：同じ id なら、かかる時間に関係なく dispatch した順に反映される",
                thunks: [
                    .init(name: "1", milliseconds: 200, policy: .serial(id: "queue")),
                    .init(name: "2", milliseconds: 100, policy: .serial(id: "queue")),
                    .init(name: "3", milliseconds: 10, policy: .serial(id: "queue")),
                ],
                expected: ["1", "2", "3"]
            ),
            ThunkPolicyTestCase(
                purpose: "serial：id が違えば互いに待たず、終わった順に反映される",
                thunks: [
                    .init(name: "a", milliseconds: 300, policy: .serial(id: "a")),
                    .init(name: "b", milliseconds: 50, policy: .serial(id: "b")),
                ],
                expected: ["b", "a"]
            ),
        ])
        func overlappingThunksFollowTheirPolicy(testCase: ThunkPolicyTestCase) async {
            let store = makeLogStore()

            var tasks: [Task<Void, Never>] = []
            for thunk in testCase.thunks {
                tasks.append(Task {
                    await store.dispatch(appendThunk(thunk.name, milliseconds: thunk.milliseconds, policy: thunk.policy))
                })
                try? await Task.sleep(for: .milliseconds(20))
            }
            for task in tasks { await task.value }

            #expect(store.state.log == testCase.expected)
        }

        @Test("開始前にキャンセルされた Thunk の本体は実行されない")
        func thunkCancelledBeforeItStartsDoesNotRun() async {
            let recorder = Recorder()
            let store = makeLogStore()
            let recordingThunk = { (name: String) in
                Redux.ThunkAction<LogState>(policy: .cancelInFlight(id: "load"), function: { _ in
                    await recorder.record(name)
                    try? await Task.sleep(for: .milliseconds(50))
                    return LogAction.append(name)
                }, className: "Test")
            }

            // Typed as Redux.Action, so the second thunk is dispatched with no suspension in
            // between: it cancels the first one before its task gets to run.
            let first: Redux.Action = recordingThunk("first")
            store.dispatch(first)
            await store.dispatch(recordingThunk("second"))

            #expect(await recorder.entries == ["second"])
            #expect(store.state.log == ["second"])
        }

        @Test("キャンセルされた Thunk からの dispatch は反映されない")
        func cancelledThunkCannotDispatchAnymore() async {
            let store = makeLogStore()
            let policy = Redux.ThunkPolicy.cancelInFlight(id: "check")
            // Like a request that fails with a cancellation error and reports it before returning.
            let reportsOnFailure = Redux.ThunkAction<LogState>(policy: policy, function: { store in
                store.dispatch(LogAction.append("started"))
                do {
                    try await Task.sleep(for: .milliseconds(300))
                    return LogAction.append("finished")
                } catch {
                    store.dispatch(LogAction.append("error"))
                    await store.dispatch(appendThunk("nested", milliseconds: 0))
                    return LogAction.append("failed")
                }
            }, className: "Test")

            let first = Task { await store.dispatch(reportsOnFailure) }
            try? await Task.sleep(for: .milliseconds(20))
            await store.dispatch(appendThunk("second", milliseconds: 10, policy: policy))
            await first.value

            #expect(store.state.log == ["started", "second"])
        }

        @Test("serial の Thunk は、ほかの Thunk や普通の Action を待たせない")
        func serialDoesNotBlockOtherThunks() async {
            let store = makeLogStore()

            let serial = Task { await store.dispatch(appendThunk("serial", milliseconds: 200, policy: .serial(id: "queue"))) }
            try? await Task.sleep(for: .milliseconds(20))
            await store.dispatch(appendThunk("concurrent", milliseconds: 10))
            store.dispatch(LogAction.append("plain"))

            #expect(store.state.log == ["concurrent", "plain"])
            await serial.value
            #expect(store.state.log == ["concurrent", "plain", "serial"])
        }

        @Test("Store が解放されると、実行中の Thunk はキャンセルされる")
        func releasingTheStoreCancelsRunningThunks() async {
            let recorder = Recorder()
            var store: Redux.LocalStore<LogState>? = makeLogStore()

            // Typed as Redux.Action, so dispatch starts the thunk without waiting for it.
            let longThunk: Redux.Action = Redux.ThunkAction<LogState>(function: { _ in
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
    }

    @Suite
    @MainActor
    struct ThunksAndPlainActions {

        struct DispatchOrderTestCase: TestCase {
            enum Step {
                case plain(String)
                case thunk(String, milliseconds: Int)
            }

            let purpose: String
            let steps: [Step]
            /// The log right after each step.
            let expected: [[String]]
        }

        @Test("1 つの Task の中では、dispatch した順に State へ反映される", arguments: [
            DispatchOrderTestCase(
                purpose: "await した Thunk だけの場合、かかる時間に関係なく順番どおりになる",
                steps: [
                    .thunk("A", milliseconds: 150),
                    .thunk("B", milliseconds: 10),
                    .thunk("C", milliseconds: 80),
                ],
                expected: [["A"], ["A", "B"], ["A", "B", "C"]]
            ),
            DispatchOrderTestCase(
                purpose: "普通の Action と await した Thunk を混ぜても、順番どおりになる",
                steps: [
                    .plain("1"),
                    .thunk("2", milliseconds: 50),
                    .plain("3"),
                    .thunk("4", milliseconds: 10),
                ],
                expected: [["1"], ["1", "2"], ["1", "2", "3"], ["1", "2", "3", "4"]]
            ),
        ])
        func dispatchOrderInOneTaskIsTheStateOrder(testCase: DispatchOrderTestCase) async {
            let store = makeLogStore()

            var logs: [[String]] = []
            for step in testCase.steps {
                switch step {
                case .plain(let entry):
                    store.dispatch(LogAction.append(entry))
                case .thunk(let name, let milliseconds):
                    await store.dispatch(appendThunk(name, milliseconds: milliseconds))
                }
                logs.append(store.state.log)
            }

            #expect(logs == testCase.expected)
        }

        @Test("Thunk の中でも、dispatch した順に State へ反映される")
        func insideAThunkDispatchOrderIsTheStateOrder() async {
            let store = makeLogStore()
            let outer = Redux.ThunkAction<LogState>(function: { context in
                context.dispatch(LogAction.append("1"))
                await context.dispatch(appendThunk("2", milliseconds: 30))
                context.dispatch(LogAction.append("3"))
                return LogAction.append("4")
            }, className: "Test")

            await store.dispatch(outer)

            #expect(store.state.log == ["1", "2", "3", "4"])
        }

        @Test("Redux.Action 型で dispatch した Thunk は待たれず、直後の普通の Action が先に反映される")
        func thunkTypedAsActionIsNotWaitedFor() async {
            let store = makeLogStore()
            let fireAndForget: Redux.Action = appendThunk("thunk", milliseconds: 50)

            store.dispatch(fireAndForget)
            store.dispatch(LogAction.append("plain"))
            #expect(store.state.log == ["plain"])

            try? await Task.sleep(for: .milliseconds(150))
            #expect(store.state.log == ["plain", "thunk"])
        }

        @Test("await は自分の Thunk だけを待ち、Middleware が送った別の Thunk は待たない")
        func awaitWaitsOnlyForItsOwnThunkNotOneMiddlewareSent() async {
            // While `main` goes through the chain, middleware sends a slower thunk.
            var sentSide = false
            let sendSide: Redux.Middleware<LogState> = { store, action in
                if action is Redux.ThunkAction<LogState>, !sentSide {
                    sentSide = true
                    let side: Redux.Action = appendThunk("side", milliseconds: 200)
                    store.dispatch(side)
                }
                return action
            }
            let store = makeLogStore([sendSide, Redux.thunkMiddleware()])

            await store.dispatch(appendThunk("main", milliseconds: 20))
            #expect(store.state.log == ["main"])

            try? await Task.sleep(for: .milliseconds(300))
            #expect(store.state.log == ["main", "side"])
        }

        @Test("Thunk の結果の Action は、先頭から全部の Middleware を通る")
        func thunkResultGoesThroughTheWholeChainAgain() async {
            let trace = Trace()
            let store = makeLogStore([trace.middleware("before"), Redux.thunkMiddleware(), trace.middleware("after")])

            await store.dispatch(appendThunk("result", milliseconds: 10))

            #expect(trace.entries == ["before:thunk", "before:result", "after:result"])
        }
    }

    @Suite
    @MainActor
    struct Builder {

        struct BuilderTestCase: TestCase {
            let purpose: String
            let makeBuilder: @MainActor @Sendable () -> LocalStoreBuilder<LogState>
            /// Both what the thunk's body recorded and the log.
            let expected: [String]
        }

        @Test("Builder の設定によって、Thunk が実行されるかどうかが決まる", arguments: [
            BuilderTestCase(
                purpose: "stub の Store では、Thunk が実行されない",
                makeBuilder: { .create(initialState: LogState(), type: .stub) },
                expected: []
            ),
            BuilderTestCase(
                purpose: "normal の Store では、既定の Middleware によって Thunk が実行される",
                makeBuilder: {
                    .create(
                        initialState: LogState(),
                        type: .normal,
                        globalStore: Redux.GlobalStore(reducer: ApplicationState.reducer)
                    )
                },
                expected: ["ran"]
            ),
            BuilderTestCase(
                purpose: "thunkMiddleware を追加した Store では、Thunk が実行される",
                makeBuilder: {
                    .create(initialState: LogState(), reducer: LogState.reducer)
                        .withMiddleware(Redux.thunkMiddleware())
                },
                expected: ["ran"]
            ),
        ])
        func builderDecidesWhetherThunksRun(testCase: BuilderTestCase) async {
            let recorder = Recorder()
            let store = testCase.makeBuilder().build()

            await store.dispatch(Redux.ThunkAction<LogState>(function: { _ in
                await recorder.record("ran")
                return LogAction.append("ran")
            }, className: "Test"))

            #expect(await recorder.entries == testCase.expected)
            #expect(store.state.log == testCase.expected)
        }

        @Test("stub の Store では、普通の Action を dispatch しても State が変わらない")
        func stubStoreIgnoresPlainActions() {
            let initial = LogState(log: ["initial"])
            let store = LocalStoreBuilder.create(initialState: initial, type: .stub).build()

            store.dispatch(LogAction.append("a"))

            #expect(store.state == initial)
        }

        struct DelayRequestTestCase: TestCase {
            let purpose: String
            let makeBuilder: @MainActor @Sendable () -> LocalStoreBuilder<LogState>
            /// The log 500ms after the dispatch. The delay is 1 second; the thunk itself takes 10ms.
            let expected: [String]
        }

        @Test("enableDelayRequest を付けたときだけ、Thunk の実行が遅れる", arguments: [
            DelayRequestTestCase(
                purpose: "付けなければ、Thunk はすぐに実行される",
                makeBuilder: {
                    .create(initialState: LogState(), reducer: LogState.reducer)
                        .withMiddleware(Redux.thunkMiddleware())
                },
                expected: ["thunk"]
            ),
            DelayRequestTestCase(
                purpose: "normal の Store に付けると、Thunk の実行が遅れる",
                makeBuilder: {
                    .create(
                        initialState: LogState(),
                        type: .normal,
                        globalStore: Redux.GlobalStore(reducer: ApplicationState.reducer)
                    )
                    .enableDelayRequest()
                },
                expected: []
            ),
            DelayRequestTestCase(
                purpose: "thunkMiddleware を追加する前に付けても、Thunk の実行が遅れる",
                makeBuilder: {
                    .create(initialState: LogState(), reducer: LogState.reducer)
                        .enableDelayRequest()
                        .withMiddleware(Redux.thunkMiddleware())
                },
                expected: []
            ),
        ])
        func enableDelayRequestDelaysThunks(testCase: DelayRequestTestCase) async {
            let store = testCase.makeBuilder().build()

            let task = Task { await store.dispatch(appendThunk("thunk")) }
            try? await Task.sleep(for: .milliseconds(500))
            #expect(store.state.log == testCase.expected)

            // Delayed or not, the thunk runs in the end.
            await task.value
            #expect(store.state.log == ["thunk"])
        }
    }
}
