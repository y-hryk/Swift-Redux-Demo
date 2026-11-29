//
//  SignInAndAuthTests.swift
//  Swift-Redux-DemoTests
//

import Foundation
import Testing
@testable import Swift_Redux_Demo

/// Counts `signIn()` calls. Other methods are unused.
private final class StubUserRepository: UserRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var _signInCount = 0

    var signInCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _signInCount
    }

    private func recordSignIn() {
        lock.lock(); defer { lock.unlock() }
        _signInCount += 1
    }

    func signIn() async throws {
        recordSignIn()
    }

    func isSignIn() async throws -> Bool { false }
    func getUsers() async throws -> User { fatalError("unused") }
    func signOut() async throws {}
}

@MainActor
private func withUserRepository(_ repository: UserRepository, _ body: () async -> Void) async {
    let original = InjectedValues[\.userRepository]
    InjectedValues[\.userRepository] = repository
    await body()
    InjectedValues[\.userRepository] = original
}

@MainActor
private func makeSignInStore(_ state: SignInState = SignInState()) -> Redux.LocalStore<SignInState> {
    Redux.LocalStore(initialState: state, reducer: SignInState.reducer, middleware: [Redux.thunkMiddleware()])
}

// MARK: - Sign in

// Serialized: the repository is injected globally.
@Suite(.serialized)
@MainActor
struct SignInTests {

    @Test func signInIsSkippedWhileAlreadyInProgress() async {
        let repository = StubUserRepository()
        await withUserRepository(repository) {
            var inProgress = SignInState()
            inProgress.showProgress = true
            let store = makeSignInStore(inProgress)

            await store.dispatch(SignInStateActionCreator<SignInState>().signIn())

            #expect(repository.signInCount == 0)
            #expect(store.state.showProgress)
        }
    }

    // Takes about 4 seconds: the sign-in thunk animates its progress.
    @Test func doubleTapSignsInOnce() async {
        let repository = StubUserRepository()
        await withUserRepository(repository) {
            let store = makeSignInStore()
            let creator = SignInStateActionCreator<SignInState>()

            let first = Task { await store.dispatch(creator.signIn()) }
            let second = Task { await store.dispatch(creator.signIn()) }

            // The second tap returns right away while the first is still running.
            await second.value
            #expect(store.state.showProgress)

            await first.value
            #expect(repository.signInCount == 1)
            #expect(!store.state.showProgress)
        }
    }
}

// MARK: - Authentication check on the splash screen

struct AuthenticationVerifiedReducerTests {

    private func state(startScreen: StartScreen) -> ApplicationState {
        var state = ApplicationState()
        state.startScreen = startScreen
        return state
    }

    @Test func appliesWhileOnTheSplashScreen() {
        let signedIn = ApplicationState.reducer(
            state(startScreen: .splash), ApplicationAction.authenticationVerified(isSignedIn: true))
        #expect(signedIn.startScreen == .signedIn)

        let signedOut = ApplicationState.reducer(
            state(startScreen: .splash), ApplicationAction.authenticationVerified(isSignedIn: false))
        #expect(signedOut.startScreen == .signedOut)
    }

    @Test func doesNotOverwriteAScreenChosenWhileWaiting() {
        // e.g. a 503 switched to maintenance during the splash screen's check.
        let result = ApplicationState.reducer(
            state(startScreen: .maintenance), ApplicationAction.authenticationVerified(isSignedIn: true))
        #expect(result.startScreen == .maintenance)
    }
}
