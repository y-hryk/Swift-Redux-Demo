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

    @Test("サインインの処理中は、新しいサインインを始めない")
    func signInIsSkippedWhileAlreadyInProgress() async {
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
    @Test("サインインボタンを連打しても、サインインは 1 回だけ実行される")
    func doubleTapSignsInOnce() async {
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

    struct AuthenticationVerifiedTestCase: TestCase {
        let purpose: String
        let startScreen: StartScreen
        let isSignedIn: Bool
        let expected: StartScreen
    }

    @Test("認証確認の結果は、スプラッシュ画面のときだけ反映される", arguments: [
        AuthenticationVerifiedTestCase(
            purpose: "スプラッシュ画面でサインイン済みなら、サインイン後の画面になる",
            startScreen: .splash,
            isSignedIn: true,
            expected: .signedIn
        ),
        AuthenticationVerifiedTestCase(
            purpose: "スプラッシュ画面で未サインインなら、サインイン画面になる",
            startScreen: .splash,
            isSignedIn: false,
            expected: .signedOut
        ),
        // e.g. a 503 switched to maintenance during the splash screen's check.
        AuthenticationVerifiedTestCase(
            purpose: "確認中にメンテナンス画面へ切り替わっていたら、上書きしない",
            startScreen: .maintenance,
            isSignedIn: true,
            expected: .maintenance
        ),
    ])
    func resultAppliesOnlyOnTheSplashScreen(testCase: AuthenticationVerifiedTestCase) {
        var state = ApplicationState()
        state.startScreen = testCase.startScreen

        let result = ApplicationState.reducer(
            state, ApplicationAction.authenticationVerified(isSignedIn: testCase.isSignedIn))

        #expect(result.startScreen == testCase.expected)
    }
}
