//
//  ActionTracer.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/09/10.
//

import CustomDump

struct ActionTracer {
    /// - Parameter thunkCaller: the `ActionCreator.function` whose thunk produced `action`, if any.
    static func trace<State: Redux.State>(before: State, after: State, action: Redux.Action, thunkCaller: String? = nil) {
#if DEBUG
        var log = ""

        if let thunkCaller {
            log += "\n➡️ ThunkAction: \(thunkCaller)"
            log += "\n➡️➡️ New Action: \(type(of: action)).\(action)"
        } else {
            log += "\n➡️ Action: \(type(of: action)).\(action)"
        }

        log = log.replacingOccurrences(of: "Swift_Redux_Demo.", with: "")

        if let diff = diff(before, after) {
            log += "\n✅ State change \n\(diff)"
        } else {
            log += "\n✅ State change \nNo difference"
        }
        print(log)
#endif
    }
}
