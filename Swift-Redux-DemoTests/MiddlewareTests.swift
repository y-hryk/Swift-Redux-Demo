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

/// A local store wired to its own GlobalStore with the same middleware, in the same order,
/// as `LocalStoreBuilder`'s default (but without touching the app-wide `globalStore`).
@MainActor
private struct Harness {
    let globalStore: Redux.GlobalStore
    let localStore: Redux.LocalStore<ActionLogState>

    init(initialGlobalState: ApplicationState = ApplicationState()) {
        globalStore = Redux.GlobalStore(initialState: initialGlobalState, reducer: ApplicationState.reducer)
        localStore = Redux.LocalStore(
            initialState: ActionLogState(),
            reducer: ActionLogState.reducer,
            middleware: [
                Redux.thunkMiddleware(),
                Redux.errorToastMiddleware(),
                Redux.webApiErrorHandleMiddleware(),
                Redux.globalActionMiddleware(globalStore: globalStore),
            ]
        )
    }

    var global: ApplicationState { globalStore.state }
    var localActions: [String] { localStore.state.receivedActions }
}

// MARK: - GlobalStore

@Suite(.serialized)
@MainActor
struct GlobalStoreTests {

    @Test func dispatchAppliesTheReducerBeforeReturning() {
        let store = Redux.GlobalStore(reducer: ApplicationState.reducer)
        let movie = MovieDetail.preview()

        store.dispatch(FavoriteStateAction.movieAddedToFavorites(movie))
        #expect(store.state.favoriteState.isFavorite(movieId: movie.id))

        store.dispatch(FavoriteStateAction.movieRemovedFromFavorites(movie))
        #expect(!store.state.favoriteState.isFavorite(movieId: movie.id))
    }

    @Test func toastSurvivesTheSplashReset() {
        let store = Redux.GlobalStore(reducer: ApplicationState.reducer)
        let toast = Toast(style: .success, message: "Login successful")

        // What the sign-in thunk does, back to back in one main-actor turn.
        store.dispatch(ToastStateAction.didReceiveToast(toast))
        store.dispatch(ApplicationAction.startScreenChanged(startScreen: .splash))

        #expect(store.state.toastState.toast == toast)
        #expect(store.state.startScreen == .splash)
    }

    @Test func actionsAreAppliedInDispatchOrder() {
        let store = Redux.GlobalStore(reducer: ApplicationState.reducer)

        store.dispatch(ApplicationAction.startScreenChanged(startScreen: .signedIn))
        store.dispatch(ApplicationAction.startScreenChanged(startScreen: .maintenance))
        store.dispatch(ApplicationAction.startScreenChanged(startScreen: .signedOut))

        #expect(store.state.startScreen == .signedOut)
    }
}

// MARK: - globalActionMiddleware

@Suite(.serialized)
@MainActor
struct GlobalActionMiddlewareTests {

    @Test func globalActionGoesToTheGlobalStoreOnly() {
        let harness = Harness()
        let toast = Toast(style: .success, message: "hello")

        harness.localStore.dispatch(ToastStateAction.didReceiveToast(toast))

        #expect(harness.global.toastState.toast == toast)
        #expect(harness.localActions.isEmpty)
    }

    @Test func localActionGoesToTheLocalStoreOnly() {
        let harness = Harness()
        let before = harness.global

        harness.localStore.dispatch(LocalOnlyAction.ping)

        #expect(harness.localActions == ["ping"])
        #expect(harness.global == before)
    }

    @Test func globalActionReturnedByAThunkIsForwarded() async {
        let harness = Harness()

        await harness.localStore.dispatch(Redux.ThunkAction<ActionLogState>(function: { _, _ in
            ApplicationAction.startScreenChanged(startScreen: .signedIn)
        }, className: "Test"))

        #expect(harness.global.startScreen == .signedIn)
        #expect(harness.localActions.isEmpty)
    }
}

// MARK: - errorToastMiddleware

@Suite(.serialized)
@MainActor
struct ErrorToastMiddlewareTests {

    @Test func applicationErrorShowsItsTitleAndMessage() {
        let harness = Harness()

        harness.localStore.dispatch(ApplicationAction.errorReceived(
            NetworkError.badRequest(code: 400, message: "sample error")
        ))

        #expect(harness.global.toastState.toast == Toast(
            style: .error, title: "StatusCode 400", message: "sample error"
        ))
    }

    @Test func otherErrorShowsItsLocalizedDescription() {
        let harness = Harness()
        let error = URLError(.timedOut)

        harness.localStore.dispatch(ApplicationAction.errorReceived(error))

        #expect(harness.global.toastState.toast == Toast(
            style: .error, message: error.localizedDescription
        ))
    }

    @Test func nonErrorActionsDoNotShowAToast() {
        let harness = Harness()

        harness.localStore.dispatch(ApplicationAction.startScreenChanged(startScreen: .signedIn))

        #expect(harness.global.toastState.toast == nil)
    }

    @Test func errorReturnedByAThunkShowsAToast() async {
        let harness = Harness()

        await harness.localStore.dispatch(Redux.ThunkAction<ActionLogState>(function: { _, _ in
            ApplicationAction.errorReceived(NetworkError.server(code: 500))
        }, className: "Test"))

        #expect(harness.global.toastState.toast?.title == "StatusCode 500")
    }
}

// MARK: - webApiErrorHandleMiddleware

@Suite(.serialized)
@MainActor
struct WebApiErrorHandleMiddlewareTests {

    @Test func unauthorizedStartsSignOutAndShowsAToast() {
        let harness = Harness()

        harness.localStore.dispatch(ApplicationAction.errorReceived(NetworkError.unauthorized))

        #expect(harness.global.authenticationState.shouldLogoutTriger)
        #expect(harness.global.toastState.toast?.title == "StatusCode 401")
    }

    @Test func serviceUnavailableShowsTheMaintenanceScreenAndAToast() {
        let harness = Harness()

        harness.localStore.dispatch(ApplicationAction.errorReceived(NetworkError.serviceUnavailable))

        #expect(harness.global.startScreen == .maintenance)
        #expect(harness.global.toastState.toast?.title == "StatusCode 503")
    }

    @Test func otherErrorsOnlyShowAToast() {
        var initial = ApplicationState()
        initial.startScreen = .signedIn
        let harness = Harness(initialGlobalState: initial)

        harness.localStore.dispatch(ApplicationAction.errorReceived(NetworkError.badRequest(code: 400, message: "x")))

        #expect(harness.global.startScreen == .signedIn)
        #expect(!harness.global.authenticationState.shouldLogoutTriger)
        #expect(harness.global.toastState.toast?.title == "StatusCode 400")
    }

    @Test func unauthorizedFromAThunkStartsSignOut() async {
        let harness = Harness()

        await harness.localStore.dispatch(Redux.ThunkAction<ActionLogState>(function: { _, _ in
            ApplicationAction.errorReceived(NetworkError.unauthorized)
        }, className: "Test"))

        #expect(harness.global.authenticationState.shouldLogoutTriger)
    }
}
