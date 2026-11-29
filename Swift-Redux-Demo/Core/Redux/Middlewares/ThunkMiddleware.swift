//
//  ThunkMiddleware.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2024/09/15.
//

extension Redux {
    /// Starts thunks, like redux-thunk: it doesn't wait for them, so the chain never stops.
    /// The store runs each thunk in its own task, as its `ThunkPolicy` allows.
    ///
    /// Middleware placed before this one sees thunks and can replace or stop them;
    /// middleware after it only sees plain actions. Without it, thunks don't run.
    static func thunkMiddleware<S: Redux.State>() -> Redux.Middleware<S> {
        return { store, action in
            guard let thunk = action as? Redux.ThunkAction<S> else { return action }
            store.startThunk(thunk)
            return nil
        }
    }
}
