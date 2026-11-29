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
    /// To emit another action, call `store.send(_:)`; it is reduced right after the current one.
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

        /// Same as `LocalStore.dispatch(_:)`. Does nothing once the store is gone.
        @MainActor
        func dispatch(_ action: Redux.Action) async {
            await box.store?.dispatch(action)
        }
    }

    @MainActor
    final class WeakStoreBox<S: Redux.State>: Sendable {
        weak var store: Redux.LocalStore<S>?

        init(store: Redux.LocalStore<S>) {
            self.store = store
        }
    }

    struct ThunkAction<S: Redux.State>: Action {
        let policy: ThunkPolicy
        let function: @Sendable (Redux.ThunkContext<S>, Action) async -> Action?
        let className: String
        let functionName: String

        init(policy: ThunkPolicy = .concurrent,
             function: @Sendable @escaping (Redux.ThunkContext<S>, Action) async -> Action?,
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
