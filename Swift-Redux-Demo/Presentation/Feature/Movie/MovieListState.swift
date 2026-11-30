//
//  MovieListState.swift
//  MovieAppDemo
//
//  Created by h.yamaguchi on 2024/09/07.
//

import UIKit

struct MovieListState: Redux.State {
    var movieList: AsyncValue<MovieList>
    /// True while the next page is being loaded. Used to skip a second load-more request.
    var isLoadingMore = false
}

extension MovieListState {
    init() {
        movieList = .loading
        isLoadingMore = false
    }
    
    static func preview() -> MovieListState {
        MovieListState(movieList: .data(value: MovieList.preview()))
    }
}

extension MovieListState {
    static let reducer: Redux.Reducer<Self> = { state, action in
        var state = state
        
        guard let action = action as? MovieListStateAction else {
            return state
        }
        
        switch action {
        case MovieListStateAction.movieListReceived(let movieList):
            state.movieList = movieList
            state.isLoadingMore = false

        case MovieListStateAction.moreMoviesRequested:
            state.isLoadingMore = true

        case MovieListStateAction.moreMoviesListReceived(let page):
            state.isLoadingMore = false
            // Only append the page right after the current one. Drops a result that arrives
            // after a refresh reset the list, or the same page arriving twice.
            guard let current = state.movieList.value,
                  page.currentPage == current.currentPage + 1 else { break }
            state.movieList = .data(value: MovieList(currentPage: page.currentPage,
                                                     totalPages: page.totalPages,
                                                     results: current.results + page.results))

        case MovieListStateAction.moreMoviesFailed:
            state.isLoadingMore = false
        }
        return state
    }
}
