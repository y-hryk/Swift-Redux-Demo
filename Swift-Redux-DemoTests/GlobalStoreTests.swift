//
//  GlobalStoreTests.swift
//  Swift-Redux-DemoTests
//

import Testing
@testable import Swift_Redux_Demo

@Suite(.serialized)
@MainActor
struct GlobalStoreTests {

    @Test("Action は、dispatch から戻る前に反映される")
    func dispatchAppliesTheReducerBeforeReturning() {
        let store = Redux.GlobalStore(reducer: ApplicationState.reducer)
        let movie = MovieDetail.preview()

        store.dispatch(FavoriteStateAction.movieAddedToFavorites(movie))
        #expect(store.state.favoriteState.isFavorite(movieId: movie.id))

        store.dispatch(FavoriteStateAction.movieRemovedFromFavorites(movie))
        #expect(!store.state.favoriteState.isFavorite(movieId: movie.id))
    }

    @Test("スプラッシュ画面への切り替えで State を初期化しても、トーストは残る")
    func toastSurvivesTheSplashReset() {
        let store = Redux.GlobalStore(reducer: ApplicationState.reducer)
        let toast = Toast(style: .success, message: "Login successful")

        // What the sign-in thunk does, back to back in one main-actor turn.
        store.dispatch(ToastStateAction.didReceiveToast(toast))
        store.dispatch(ApplicationAction.startScreenChanged(startScreen: .splash))

        #expect(store.state.toastState.toast == toast)
        #expect(store.state.startScreen == .splash)
    }

    @Test("続けて dispatch すると、dispatch した順に 1 つずつ反映される")
    func actionsAreAppliedInDispatchOrder() {
        let store = Redux.GlobalStore(reducer: ApplicationState.reducer)

        let screens: [StartScreen] = [.signedIn, .maintenance, .signedOut]

        var applied: [StartScreen] = []
        for screen in screens {
            store.dispatch(ApplicationAction.startScreenChanged(startScreen: screen))
            applied.append(store.state.startScreen)
        }

        #expect(applied == screens)
    }
}
