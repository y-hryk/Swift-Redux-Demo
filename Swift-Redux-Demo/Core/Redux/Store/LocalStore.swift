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
    /// - Plain actions are reduced synchronously on the main actor, in the order they are
    ///   dispatched. An action sent while another is being reduced (e.g. from middleware) is
    ///   buffered and reduced right after it.
    /// - Thunks run concurrently in their own tasks, as their `ThunkPolicy` allows. The action
    ///   a thunk returns is reduced when the thunk finishes.
    @MainActor
    final class LocalStore<State: Redux.State>: ObservableObject {
        @Published private(set) var state: State
        private let reducer: Redux.Reducer<State>
        private let middleware: [Redux.Middleware<State>]
        private let isTraceEnabled: Bool
        private let isThunkEnabled: Bool
        private let isDelayRequestEnabled: Bool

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

        init(
            initialState: State,
            reducer: @escaping Redux.Reducer<State>,
            middleware: [Redux.Middleware<State>],
            isTraceEnabled: Bool = false,
            isThunkEnabled: Bool = true,
            isDelayRequestEnabled: Bool = false
        ) {
            self.reducer = reducer
            self.middleware = middleware
            self.isTraceEnabled = isTraceEnabled
            self.isThunkEnabled = isThunkEnabled
            self.isDelayRequestEnabled = isDelayRequestEnabled
            self._state = Published(wrappedValue: initialState)
        }

        deinit {
            for running in runningThunks.values {
                running.task.cancel()
            }
        }

        // MARK: - Dispatch

        /// Plain action: reduced before this returns, without suspending (no `await` needed).
        /// If another action is being reduced right now (e.g. this is called from middleware),
        /// it is reduced right after that one.
        ///
        /// A thunk passed here with a static type of `Redux.Action` is started without waiting
        /// for it; use the `ThunkAction` overload to wait.
        func dispatch(_ action: Redux.Action) {
            dispatch(action, thunkCaller: nil)
        }

        /// Thunk: started according to its policy; returns once it has finished and its
        /// result has been reduced (or it was cancelled or skipped).
        func dispatch(_ thunk: Redux.ThunkAction<State>) async {
            await start(thunk)?.value
        }

        private func dispatch(_ action: Redux.Action, thunkCaller: String?) {
            if let thunk = action as? Redux.ThunkAction<State> {
                start(thunk)
                return
            }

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

            if let thunk = newAction as? Redux.ThunkAction<State> {
                start(thunk)
                return
            }

            let currentState = state
            let newState = reducer(currentState, newAction)
            if isTraceEnabled {
                ActionTracer.trace(before: currentState, after: newState, action: newAction, thunkCaller: thunkCaller)
            }
            state = newState
        }

        // MARK: - Thunks

        @discardableResult
        private func start(_ thunk: Redux.ThunkAction<State>) -> Task<Void, Never>? {
            guard isThunkEnabled else { return nil }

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
            let isDelayRequestEnabled = isDelayRequestEnabled

            let task = Task { [weak self] in
                await previousTask?.value
                if isDelayRequestEnabled {
                    try? await Task.sleep(for: .seconds(1))
                }

                var result: Redux.Action?
                if !Task.isCancelled {
                    result = await thunk.function(context, thunk)
                }

                // A cancelled thunk's result is dropped (it is usually a CancellationError anyway).
                if !Task.isCancelled, let result, let self {
                    if let nextThunk = result as? Redux.ThunkAction<State> {
                        await self.start(nextThunk)?.value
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
