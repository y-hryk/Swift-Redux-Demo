//
//  SignInStateAction.swift
//  MovieAppDemo
//
//  Created by h.yamaguchi on 2024/09/17.
//

import Foundation

enum SignInStateAction: Redux.Action {
    case progressUpdated(Float)
    case progressShown(Bool)
    case userNameUpdated(String)
    case passwordUpdated(String)
}

struct SignInStateActionCreator<State: Redux.State> {
    @Injected(\.userRepository) private var userRepository: UserRepository
}

extension SignInStateActionCreator where State == SignInState {
    /// Signs in. Does nothing while a sign-in is already in progress (e.g. a double tap).
    ///
    /// Keep the guard and the `progressShown(true)` dispatch free of `await` so a second
    /// tap can't slip in between them.
    func signIn() async -> Redux.ThunkAction<State> {
        Redux.ThunkAction(function: { store, action in
            // Start: skip if already signing in, otherwise mark it started, without suspending.
            guard store.state?.showProgress == false else { return nil }
            store.dispatch(SignInStateAction.progressShown(true))

            do {
                try? await Task.sleep(for: .seconds(0.5))
                store.dispatch(SignInStateAction.progressUpdated(0.25))
                try? await Task.sleep(for: .seconds(1))
                store.dispatch(SignInStateAction.progressUpdated(0.45))
                try? await Task.sleep(for: .seconds(0.5))
                store.dispatch(SignInStateAction.progressUpdated(0.75))
                try? await Task.sleep(for: .seconds(1))
                store.dispatch(SignInStateAction.progressUpdated(1.0))
                try? await Task.sleep(for: .seconds(1))
                let _ = try await userRepository.signIn()
                store.dispatch(ToastStateAction.didReceiveToast(
                    Toast(style: .success, message: "Login successful")
                ))
                store.dispatch(SignInStateAction.progressShown(false))
                return ApplicationAction.startScreenChanged(startScreen: .splash)
            } catch let error {
                store.dispatch(SignInStateAction.progressShown(false))
                return ApplicationAction.errorReceived(error)
            }
        }, className: "\(type(of: self))")
    }
}
