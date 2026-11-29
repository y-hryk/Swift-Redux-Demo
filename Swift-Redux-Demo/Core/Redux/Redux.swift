//
//  Redux.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/07/15.
//

struct Redux {
    typealias Reducer<State: Redux.State> = @Sendable (State, Redux.Action) -> State

    /// Runs on the main actor, synchronously, before the reducer.
    /// Return the action to pass on (the same one or a replacement), or `nil` to stop it.
    /// To emit another action, call `store.dispatch(_:)`; it is reduced right after the current one.
    typealias Middleware<State: Redux.State> = @MainActor (Redux.LocalStore<State>, Redux.Action) -> Redux.Action?

    // State
    protocol State: Equatable, Sendable {
        static var reducer: Redux.Reducer<Self> { get }
        static func preview() -> Self
    }

    // Action
    protocol Action: Sendable {}
    protocol GlobalAction: Redux.Action {}

    /// How a thunk runs relative to other thunks dispatched to the same store.
    enum ThunkPolicy: Sendable, Equatable {
        /// Runs alongside any other thunk (default). Results are reduced as each one finishes.
        case concurrent
        /// Cancels the running thunk with the same id, so only the latest one's result is reduced.
        case cancelInFlight(id: String)
        /// Waits for the previous thunk with the same id to finish (result reduced) before starting.
        /// Don't dispatch a serial thunk from inside a thunk with the same id: it would wait for itself.
        case serial(id: String)
    }

    /// What a running thunk uses to talk to its store.
    /// It holds the store weakly, so a thunk does not keep a dismissed screen's store alive.
    struct ThunkContext<S: Redux.State>: Sendable {
        private let box: WeakStoreBox<S>

        @MainActor
        init(store: Redux.LocalStore<S>) {
            self.box = WeakStoreBox(store: store)
        }

        /// The store's current state, or `nil` once the store is gone.
        @MainActor
        var state: S? {
            box.store?.state
        }

        /// Plain action: reduced before this returns, without suspending.
        /// Same as `LocalStore.dispatch(_:)`. Does nothing once the store is gone, or once
        /// this thunk has been cancelled (like TCA's `Send`), so a superseded request
        /// can't show an error for its own cancellation.
        @MainActor
        func dispatch(_ action: Redux.Action) {
            guard !Task.isCancelled else { return }
            box.store?.dispatch(action)
        }

        /// Thunk: returns once it has finished and its result has been reduced.
        /// Same as `LocalStore.dispatch(_:)`. Does nothing once the store is gone, or once
        /// this thunk has been cancelled.
        @MainActor
        func dispatch(_ thunk: Redux.ThunkAction<S>) async {
            guard !Task.isCancelled else { return }
            await box.store?.dispatch(thunk)
        }
    }

    @MainActor
    final class WeakStoreBox<S: Redux.State>: Sendable {
        weak var store: Redux.LocalStore<S>?

        init(store: Redux.LocalStore<S>) {
            self.store = store
        }
    }

    /// An async unit of work dispatched like an action.
    ///
    /// The body runs on the main actor, so everything up to its first `await` runs without
    /// interruption. To skip work that is already in flight, read `store.state` and dispatch the
    /// "started" action with no `await` in between:
    ///
    ///     guard store.state?.isLoading == false else { return nil }   // skip
    ///     store.dispatch(FeatureAction.loadingStarted)                // no await before this
    ///     let value = try await repository.fetch()                    // first suspension
    ///     return FeatureAction.loaded(value)
    ///
    /// Update the local state at most twice per thunk: once when it starts and once with the
    /// action it returns.
    struct ThunkAction<S: Redux.State>: Action {
        let policy: ThunkPolicy
        let function: @MainActor @Sendable (Redux.ThunkContext<S>, Action) async -> Action?
        let className: String
        let functionName: String

        init(policy: ThunkPolicy = .concurrent,
             function: @MainActor @Sendable @escaping (Redux.ThunkContext<S>, Action) async -> Action?,
             className: String,
             functionName: String = #function) {
            self.policy = policy
            self.function = function
            self.className = className
            self.functionName = functionName
        }

        func caller() -> String {
            "\(className).\(functionName)"
        }
    }
}

extension Redux.State {
    var className: String {
        String(describing: type(of: self))
    }
}
