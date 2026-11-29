//
//  MovieListStateAction.swift
//  MovieAppDemo
//
//  Created by h.yamaguchi on 2024/09/07.
//

import Foundation

enum MovieListStateAction: Redux.Action {
    case movieListReceived(AsyncValue<MovieList>)
    /// Loading the next page started.
    case moreMoviesRequested
    /// The next page arrived.
    case moreMoviesListReceived(MovieList)
    /// Loading the next page failed.
    case moreMoviesFailed
}

struct MovieListStateActionCreator<State: Redux.State> {
    @Injected(\.movieRepository) private var movieRepository: MovieRepository
    
    /// Loads the first page. Only the latest request counts (first load, pull to refresh, retry).
    func movieListRequested() -> Redux.ThunkAction<State> {
        Redux.ThunkAction(policy: .cancelInFlight(id: "movieList"), function: { store, action in
            do {
                let movieList = try await movieRepository.getMovieTopRated(page: nil)
                return MovieListStateAction.movieListReceived(.data(value: movieList))
            } catch let error {
                store.dispatch(ApplicationAction.errorReceived(error))
                return MovieListStateAction.movieListReceived(.error(error: error))
            }
        }, className: "\(type(of: self))")
    }
}

extension MovieListStateActionCreator where State == MovieListState {
    /// Loads the next page. Does nothing while a page is already loading or there is no next page.
    ///
    /// Updates the local state twice: `moreMoviesRequested` when it starts and the returned
    /// action when it ends. Keep the guard and the `moreMoviesRequested` dispatch free of `await`
    /// so a second request can't slip in between them.
    func movieListMoreRequested() -> Redux.ThunkAction<State> {
        Redux.ThunkAction(function: { store, action in
            // Start: decide from the current state and mark it loading, without suspending.
            guard let state = store.state,
                  !state.isLoadingMore,
                  let movieList = state.movieList.value,
                  movieList.shouldLoadData() else { return nil }
            store.dispatch(MovieListStateAction.moreMoviesRequested)

            // First suspension.
            do {
                let nextPage = try await movieRepository.getMovieTopRated(page: movieList.nextPage())
                return MovieListStateAction.moreMoviesListReceived(nextPage)
            } catch let error {
                // The toast goes to the global store; the local state is updated once, below.
                store.dispatch(ApplicationAction.errorReceived(error))
                return MovieListStateAction.moreMoviesFailed
            }
        }, className: "\(type(of: self))")
    }
}
