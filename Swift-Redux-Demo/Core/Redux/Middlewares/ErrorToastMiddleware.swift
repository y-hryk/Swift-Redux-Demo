//
//  ErrorToastMiddleware.swift
//  MovieAppDemo
//
//  Created by h.yamaguchi on 2024/09/20.
//

import Foundation

extension Redux {
    static func errorToastMiddleware<S: Redux.State>() -> Redux.Middleware<S> {
        return { store, action in
            if case ApplicationAction.errorReceived(let error) = action {
                let toast = if let error = error as? ApplicationError {
                    Toast(style: .error, title: error.title, message: error.message)
                } else {
                    Toast(style: .error, message: error.localizedDescription)
                }
                store.dispatch(ToastStateAction.didReceiveToast(toast))
            }
            return action
        }
    }
}
