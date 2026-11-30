//
//  LocalStoreBuilder.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/07/16.
//

import SwiftUI

// MARK: - LocalStoreBuilder with Builder Pattern
struct LocalStoreBuilder<State: Redux.State> {
    private let initialState: State
    private let reducer: Redux.Reducer<State>
    private var customMiddleware: [Redux.Middleware<State>] = []
    private var isTraceEnabled: Bool = false
    
    private init(initialState: State, reducer: @escaping Redux.Reducer<State>) {
        self.initialState = initialState
        self.reducer = reducer
    }

    // MARK: - Factory Methods
    /// - Parameter globalStore: where `.normal` forwards global actions. Tests pass their own.
    @MainActor
    static func create(
        initialState: State,
        type: Redux.LocalStoreType,
        globalStore: Redux.GlobalStore = globalStore
    ) -> LocalStoreBuilder<State> {
        switch type {
        case .normal:
            return .default(initialState: initialState, globalStore: globalStore)
        case .stub:
            return .stub(state: initialState)
        }
    }

    static func create(
        initialState: State,
        reducer: @escaping Redux.Reducer<State>
    ) -> LocalStoreBuilder<State> {
        LocalStoreBuilder(initialState: initialState, reducer: reducer)
    }

    @MainActor
    private static func `default`(
        initialState: State,
        globalStore: Redux.GlobalStore
    ) -> LocalStoreBuilder<State> {
        LocalStoreBuilder(
            initialState: initialState,
            reducer: State.reducer
        )
        .withMiddleware([
            Redux.thunkMiddleware(),
            Redux.errorToastMiddleware(),
            Redux.webApiErrorHandleMiddleware(),
            Redux.globalActionMiddleware(globalStore: globalStore)
        ])
        .enableTrace()
    }
    
    /// For previews: the state never changes, and thunks never run (no `thunkMiddleware`).
    private static func stub(state: State) -> LocalStoreBuilder<State> {
        LocalStoreBuilder(
            initialState: state,
            reducer: { state, action in state }
        )
    }
    
    // MARK: - Builder Methods
    func withMiddleware(_ middleware: @escaping Redux.Middleware<State>) -> LocalStoreBuilder<State> {
        var builder = self
        builder.customMiddleware.append(middleware)
        return builder
    }
    
    func withMiddleware(_ middleware: [Redux.Middleware<State>]) -> LocalStoreBuilder<State> {
        var builder = self
        builder.customMiddleware.append(contentsOf: middleware)
        return builder
    }

    func enableTrace() -> LocalStoreBuilder<State> {
        var builder = self
        builder.isTraceEnabled = true
        return builder
    }
    
    /// Waits one second before running each thunk, to make loading states easy to see
    /// (puts `debugDelayRequestMiddleware()` in front of the others).
    func enableDelayRequest() -> LocalStoreBuilder<State> {
        var builder = self
        builder.customMiddleware.insert(Redux.debugDelayRequestMiddleware(), at: 0)
        return builder
    }
    
    // MARK: - Build Method
    @MainActor
    func build() -> Redux.LocalStore<State> {
        Redux.LocalStore(
            initialState: initialState,
            reducer: reducer,
            middleware: customMiddleware,
            isTraceEnabled: isTraceEnabled
        )
    }
}

// MARK: - Usage
/*
// A screen's store: default middleware (thunks, error toast, Web API errors, global actions) and tracing.
let store = LocalStoreBuilder
    .create(initialState: MovieListState(), type: .normal)
    .build()

// A preview's store: the state never changes and thunks never run.
let previewStore = LocalStoreBuilder
    .create(initialState: MovieListState.preview(), type: .stub)
    .build()

// Custom configuration: pick the reducer and middleware yourself.
let customStore = LocalStoreBuilder
    .create(initialState: MovieListState(), reducer: MovieListState.reducer)
    .withMiddleware([Redux.thunkMiddleware(), Redux.errorToastMiddleware()])
    .enableTrace()
    .enableDelayRequest()   // waits one second before each thunk
    .build()
*/
