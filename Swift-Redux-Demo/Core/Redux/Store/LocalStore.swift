//
//  LocalStore.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/07/15.
//

import SwiftUI

extension Redux {
    enum LocalStoreType {
        case normal
        case stub
    }

    /// A screen's store.
    ///
    /// - Every action, thunks included, goes through the middleware chain synchronously on the
    ///   main actor, in the order it is dispatched. An action sent while another is being
    ///   handled (e.g. from middleware) is buffered and handled right after it.
    /// - Plain actions that come out of the chain are reduced.
    /// - Thunks are started by `Redux.thunkMiddleware()` (see `startThunk(_:)`): they run
    ///   concurrently in their own tasks, as their `ThunkPolicy` allows, and the action a thunk
    ///   returns is dispatched when it finishes. Without that middleware, thunks don't run.
    @MainActor
    final class LocalStore<State: Redux.State>: ObservableObject {
        @Published private(set) var state: State
        private let reducer: Redux.Reducer<State>
        private let middleware: [Redux.Middleware<State>]
        private let isTraceEnabled: Bool

        private struct BufferedAction {
            let action: Redux.Action
            let thunkCaller: String?
        }
        private var bufferedActions: [BufferedAction] = []
        private var isSending = false

        private struct RunningThunk {
            let policy: ThunkPolicy
            let task: Task<Void, Never>
        }
        private var runningThunks: [UUID: RunningThunk] = [:]
        /// Latest thunk per `cancelInFlight` / `serial` id.
        private var latestThunkIDs: [String: UUID] = [:]

        /// Set while `dispatch(_ thunk:)` runs the chain, to catch the task its thunk starts.
        private var awaitedThunkID: UUID?
        private var awaitedThunkTask: Task<Void, Never>?

        init(
            initialState: State,
            reducer: @escaping Redux.Reducer<State>,
            middleware: [Redux.Middleware<State>],
            isTraceEnabled: Bool = false
        ) {
            self.reducer = reducer
            self.middleware = middleware
            self.isTraceEnabled = isTraceEnabled
            self._state = Published(wrappedValue: initialState)
        }

        deinit {
            for running in runningThunks.values {
                running.task.cancel()
            }
        }

        // MARK: - Dispatch

        /// Plain action: reduced before this returns, without suspending (no `await` needed).
        /// If another action is being handled right now (e.g. this is called from middleware),
        /// it is handled right after that one.
        ///
        /// A thunk passed here with a static type of `Redux.Action` goes through the middleware
        /// and is started without waiting for it; use the `ThunkAction` overload to wait.
        func dispatch(_ action: Redux.Action) {
            dispatch(action, thunkCaller: nil)
        }

        /// Thunk: goes through the middleware; returns once the thunk it started has finished
        /// and its result has been reduced (or right away if it was cancelled, skipped, or
        /// stopped by middleware).
        func dispatch(_ thunk: Redux.ThunkAction<State>) async {
            let previousID = awaitedThunkID
            let previousTask = awaitedThunkTask
            awaitedThunkID = thunk.id
            awaitedThunkTask = nil
            dispatch(thunk, thunkCaller: nil)
            let task = awaitedThunkTask
            awaitedThunkID = previousID
            awaitedThunkTask = previousTask
            await task?.value
        }

        private func dispatch(_ action: Redux.Action, thunkCaller: String?) {
            bufferedActions.append(BufferedAction(action: action, thunkCaller: thunkCaller))
            guard !isSending else { return }

            isSending = true
            defer { isSending = false }
            while !bufferedActions.isEmpty {
                let next = bufferedActions.removeFirst()
                reduce(next.action, thunkCaller: next.thunkCaller)
            }
        }

        private func reduce(_ action: Redux.Action, thunkCaller: String?) {
            var currentAction: Redux.Action? = action
            for middlewareFunction in middleware {
                guard let action = currentAction else { break }
                currentAction = middlewareFunction(self, action)
            }

            guard let newAction = currentAction else { return }

            // A thunk no middleware started (e.g. a preview store without `thunkMiddleware`).
            if newAction is Redux.ThunkAction<State> { return }

            let currentState = state
            let newState = reducer(currentState, newAction)
            if isTraceEnabled {
                ActionTracer.trace(before: currentState, after: newState, action: newAction, thunkCaller: thunkCaller)
            }
            state = newState
        }

        // MARK: - Thunks

        /// Starts a thunk according to its policy. Called by `Redux.thunkMiddleware()`; other
        /// middleware should pass thunks on (or replace or stop them) instead of calling this.
        func startThunk(_ thunk: Redux.ThunkAction<State>) {
            let task = start(thunk)
            if thunk.id == awaitedThunkID {
                awaitedThunkTask = task
            }
        }

        private func start(_ thunk: Redux.ThunkAction<State>) -> Task<Void, Never> {
            var previousTask: Task<Void, Never>?
            switch thunk.policy {
            case .concurrent:
                break
            case .cancelInFlight(let key):
                if let previousID = latestThunkIDs[key] {
                    runningThunks[previousID]?.task.cancel()
                }
            case .serial(let key):
                if let previousID = latestThunkIDs[key] {
                    previousTask = runningThunks[previousID]?.task
                }
            }

            let id = UUID()
            let context = Redux.ThunkContext(store: self)

            let task = Task { [weak self] in
                await previousTask?.value

                var result: Redux.Action?
                if !Task.isCancelled {
                    result = await thunk.function(context, thunk)
                }

                // A cancelled thunk's result is dropped (it is usually a CancellationError anyway).
                if !Task.isCancelled, let result, let self {
                    if let nextThunk = result as? Redux.ThunkAction<State> {
                        await self.dispatch(nextThunk)
                    } else {
                        self.dispatch(result, thunkCaller: thunk.caller())
                    }
                }
                self?.finishThunk(id: id)
            }

            runningThunks[id] = RunningThunk(policy: thunk.policy, task: task)
            if let key = thunk.policy.key {
                latestThunkIDs[key] = id
            }
            return task
        }

        private func finishThunk(id: UUID) {
            guard let finished = runningThunks.removeValue(forKey: id) else { return }
            if let key = finished.policy.key, latestThunkIDs[key] == id {
                latestThunkIDs[key] = nil
            }
        }
    }
}

private extension Redux.ThunkPolicy {
    var key: String? {
        switch self {
        case .concurrent: nil
        case .cancelInFlight(let id), .serial(let id): id
        }
    }
}
