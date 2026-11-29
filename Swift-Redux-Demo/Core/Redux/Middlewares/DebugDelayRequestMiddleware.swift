//
//  DebugDelayRequestMiddleware.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/02/08.
//

extension Redux {
    /// Makes each thunk wait before it runs, to make loading states easy to see.
    /// Place it before `thunkMiddleware()`. The wait happens inside the thunk's own task,
    /// so other actions are not held up; a thunk cancelled while waiting doesn't run.
    static func debugDelayRequestMiddleware<S: Redux.State>(delay: Duration = .seconds(1)) -> Redux.Middleware<S> {
        return { _, action in
            guard let thunk = action as? Redux.ThunkAction<S> else { return action }
            return thunk.wrapped { context, action, body in
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return nil
                }
                return await body(context, action)
            }
        }
    }
}
