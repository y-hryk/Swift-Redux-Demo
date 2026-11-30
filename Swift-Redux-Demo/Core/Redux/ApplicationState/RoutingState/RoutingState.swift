//
//  RoutingState.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/02/01.
//

import SwiftUI

enum Tab {
    case movie
    case watchList
    case debug
}

struct RoutingState: Redux.State, Equatable {
    // tab
    var selecedTab: Tab
    // NavitionsStacks
    var movieListPaths: [RoutingPath]
    var watchListPaths: [RoutingPath]
    // mobal
    var modalPaths: [ModalItem]
}

extension RoutingState {
    init() {
        selecedTab = .movie
        movieListPaths = []
        watchListPaths = []
        modalPaths = []
    }
    
    static func preview() -> RoutingState {
        RoutingState(
            selecedTab: .movie,
            movieListPaths: [],
            watchListPaths: [],
            modalPaths: []
        )
    }
}

extension RoutingState {
    static let reducer: Redux.Reducer<Self> = { state, action in
        var state = state
        
        guard let action = action as? RoutingStateAction else {
            return state
        }
        
        switch action {
        case .tabSelected(let tab):
            state.selecedTab = tab
            
        case .routePushed(let navigation):
            switch state.selecedTab {
            case .movie:
                state.movieListPaths.append(navigation)
            case .watchList:
                state.watchListPaths.append(navigation)
            case .debug: break
            }
        case .routePopped:
            // popLast() is a no-op on an empty stack (removeLast() would crash
            // if the action arrives twice, e.g. a double tap on back).
            switch state.selecedTab {
            case .movie:
                _ = state.movieListPaths.popLast()
            case .watchList:
                _ = state.watchListPaths.popLast()
            case .debug: break
            }

        case .movieListNavigationsChanged(let paths):
            state.movieListPaths = paths
            
        case .watchListNavigationsChanged(let paths):
            state.watchListPaths = paths
            
        case .modalShown(let navigation):
            state.modalPaths.append(navigation)
            
        case .modalDismissed:
            _ = state.modalPaths.popLast()
            
        case .modalNavigationsChanged(let paths):
            state.modalPaths = paths
            
        case .routingStateReset:
            state = RoutingState()
        }
        
        return RoutingState(
            selecedTab: state.selecedTab,
            movieListPaths: state.movieListPaths,
            watchListPaths: state.watchListPaths,
            modalPaths: state.modalPaths
        )
    }
}
