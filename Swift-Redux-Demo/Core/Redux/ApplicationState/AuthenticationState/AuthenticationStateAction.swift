//
//  AuthenticationStateAction.swift
//  MovieAppDemo
//
//  Created by h.yamaguchi on 2024/09/19.
//

import UIKit

enum AuthenticationStateAction: Redux.GlobalAction {
    case authStateUpdated(Bool)
    case signOutStarted
}

struct AuthenticationStateActionCreator<State: Redux.State> {
    @Injected(\.userRepository) private var userRepository: UserRepository
    
    /// Only the latest check counts, if the splash screen starts it again.
    func verifyAuthentication() async -> Redux.ThunkAction<State> {
        Redux.ThunkAction(policy: .cancelInFlight(id: "verifyAuthentication"), function: { store, action in
            do {
                try? await Task.sleep(for: .seconds(3))
                let isSignIn = try await userRepository.isSignIn()
                // The reducer ignores this if the start screen changed while we were waiting.
                return ApplicationAction.authenticationVerified(isSignedIn: isSignIn)
            } catch _ {
                store.dispatch(AuthenticationStateAction.authStateUpdated(false))
                return ApplicationAction.authenticationVerified(isSignedIn: false)
            }
        }, className: "\(type(of: self))")
    }
    
    func signOut() async -> Redux.ThunkAction<State> {
        Redux.ThunkAction(function: { store, action in
            do {
                try await userRepository.signOut()
                store.dispatch(AuthenticationStateAction.authStateUpdated(false))
                return ApplicationAction.startScreenChanged(startScreen: .splash)
            } catch {
                return ApplicationAction.startScreenChanged(startScreen: .splash)
            }
        }, className: "\(type(of: self))")
    }
}
