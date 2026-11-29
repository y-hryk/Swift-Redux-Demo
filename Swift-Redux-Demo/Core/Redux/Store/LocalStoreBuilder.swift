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
    private var isDelayRequestEnabled: Bool = false
    private var isThunkEnabled: Bool = true
    
    private init(initialState: State, reducer: @escaping Redux.Reducer<State>) {
        self.initialState = initialState
        self.reducer = reducer
    }

    // MARK: - Factory Methods
    @MainActor
    static func create(
        initialState: State,
        type: Redux.LocalStoreType
    ) -> LocalStoreBuilder<State> {
        switch type {
        case .normal:
            return .default(initialState: initialState)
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
        initialState: State
    ) -> LocalStoreBuilder<State> {
        LocalStoreBuilder(
            initialState: initialState,
            reducer: State.reducer
        )
        .withMiddleware([
            Redux.errorToastMiddleware(),
            Redux.webApiErrorHandleMiddleware(),
            Redux.globalActionMiddleware(globalStore: globalStore)
        ])
        .enableTrace()
    }
    
    /// For previews: the state never changes and thunks never run.
    private static func stub(state: State) -> LocalStoreBuilder<State> {
        var builder = LocalStoreBuilder(
            initialState: state,
            reducer: { state, action in state }
        )
        builder.isThunkEnabled = false
        return builder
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
    
    /// Waits one second before running each thunk, to make loading states easy to see.
    func enableDelayRequest() -> LocalStoreBuilder<State> {
        var builder = self
        builder.isDelayRequestEnabled = true
        return builder
    }
    
    // MARK: - Build Method
    @MainActor
    func build() -> Redux.LocalStore<State> {
        Redux.LocalStore(
            initialState: initialState,
            reducer: reducer,
            middleware: customMiddleware,
            isTraceEnabled: isTraceEnabled,
            isThunkEnabled: isThunkEnabled,
            isDelayRequestEnabled: isDelayRequestEnabled
        )
    }
}

// MARK: - Usage Examples
/*
// Basic usage with default middleware
let store = LocalStoreBuilder
    .create(initialState: AppState(), reducer: appReducer)
    .build()

// Custom middleware configuration
let customStore = LocalStoreBuilder
    .create(initialState: AppState(), reducer: appReducer)
    .withoutDefaultMiddleware()
    .withThunk()
    .withErrorToast()
    .withMiddleware(customLoggingMiddleware)
    .withTrace()
    .build()

// Stub for testing
let testStore = LocalStoreBuilder
    .stub(state: AppState.testState)
    .build()

// Empty store
let emptyStore = LocalStoreBuilder<EmptyState>
    .createEmpty()
    .build()

// Advanced configuration
let advancedStore = LocalStoreBuilder
    .create(initialState: FeatureState(), reducer: featureReducer)
    .withMiddleware([
        customMiddleware1,
        customMiddleware2
    ])
    .withAfterMiddleware(customAfterMiddleware)
    .build()
*/
