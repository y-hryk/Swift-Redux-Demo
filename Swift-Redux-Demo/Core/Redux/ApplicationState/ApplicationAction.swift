//
//  ApplicationAction.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/09/04.
//

enum ApplicationAction: Redux.GlobalAction {
    case errorReceived(Error)
    case startScreenChanged(startScreen: StartScreen)
    /// The splash screen finished checking the sign-in state.
    /// Applied only while the start screen is still `.splash`.
    case authenticationVerified(isSignedIn: Bool)
    case indicatorShown(Bool)
}
