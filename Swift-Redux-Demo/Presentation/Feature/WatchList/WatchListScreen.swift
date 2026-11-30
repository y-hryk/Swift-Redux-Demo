//
//  WatchListScreen.swift
//  MovieAppDemo
//
//  Created by h.yamaguchi on 2024/10/06.
//

import SwiftUI

struct WatchListScreen: View {
    @StateObject var store: Redux.LocalStore<WatchListState>
    @StateBinding(\.routingState.watchListPaths, default: []) var watchListPaths
    @StateBinding(\.favoriteState.favoriteItems, default: []) var favoriteItems
    
    init(state: WatchListState,
         type: Redux.LocalStoreType = .normal) {
        _store = StateObject(wrappedValue: LocalStoreBuilder.create(
            initialState: state,
            type: type)
            .build()
        )
    }

    var body: some View {
        NavigationStack(path: Binding(
            get: { watchListPaths },
            set: { value,_ in
                store.dispatch(RoutingStateAction.watchListNavigationsChanged(value))
            }
        )) {
            ZStack {
                WatchListView(movies: favoriteItems) { movie in
                    store.dispatch(RoutingStateAction.routePushed(.movieDetail(movieId: movie.id))
                    )
                }
            }
            .navigationTitle("Watch List")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: RoutingPath.self) { path in
                // Replacing a path with another of the same screen (e.g. a deep link while a
                // detail is open) keeps the view's identity, and with it the old store.
                // A new identity per path gives each one its own store.
                path.destination()
                    .id(path)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.Background.main)
        }
    }
}

#Preview {
    let globalStore = Redux.GlobalStore(
        initialState: ApplicationState.preview(),
        reducer: ApplicationState.reducer
    )
    
    WatchListScreen(state: WatchListState(),
                    type: .stub)
        .environment(\.globalStore, globalStore)
}
