//
//  MovieListLoadMoreTests.swift
//  Swift-Redux-DemoTests
//

import Foundation
import Testing
@testable import Swift_Redux_Demo

// MARK: - Fixtures

private func movies(_ ids: ClosedRange<Int>) -> [Movie] {
    ids.map {
        Movie(id: MovieId(value: "\($0)"),
              title: "Movie \($0)",
              overview: "",
              rate: UserScore(value: 0),
              reviewersCount: 0,
              backdropPath: "",
              posterPath: "",
              releaseDateAt: "2024-01-01")
    }
}

/// Page `n` holds movies `(n-1)*2+1 ... n*2`, out of `totalPages`.
private func page(_ n: Int, of totalPages: Int = 3) -> MovieList {
    MovieList(currentPage: n, totalPages: totalPages, results: movies((n - 1) * 2 + 1 ... n * 2))
}

/// Serves `page(n)` after a delay and records every page requested.
private final class StubMovieRepository: MovieRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var _requestedPages: [Int] = []
    private let delay: Duration
    private let failure: Error?

    init(delay: Duration = .milliseconds(100), failure: Error? = nil) {
        self.delay = delay
        self.failure = failure
    }

    var requestedPages: [Int] {
        lock.lock(); defer { lock.unlock() }
        return _requestedPages
    }

    private func record(_ page: Int) {
        lock.lock(); defer { lock.unlock() }
        _requestedPages.append(page)
    }

    func getMovieTopRated(page number: Int?) async throws -> MovieList {
        record(number ?? 1)
        try await Task.sleep(for: delay)
        if let failure { throw failure }
        return page(number ?? 1)
    }

    func getMovieDetail(movieId: MovieId) async throws -> MovieDetail { fatalError("unused") }
    func getBackdrpos(movieId: MovieId) async throws -> [Backdrop] { fatalError("unused") }
    func getCreditList(movieId: MovieId) async throws -> CreditList { fatalError("unused") }
    func getReviews(movieId: MovieId) async throws -> ReviewList { fatalError("unused") }
}

@MainActor
private func makeStore(_ state: MovieListState) -> Redux.LocalStore<MovieListState> {
    Redux.LocalStore(initialState: state, reducer: MovieListState.reducer, middleware: [Redux.thunkMiddleware()])
}

/// Swaps the injected movie repository for the duration of `body`.
@MainActor
private func withMovieRepository(_ repository: MovieRepository, _ body: () async -> Void) async {
    let original = InjectedValues[\.movieRepository]
    InjectedValues[\.movieRepository] = repository
    await body()
    InjectedValues[\.movieRepository] = original
}

// MARK: - Load more

// Serialized: the repository is injected globally.
@Suite(.serialized)
@MainActor
struct MovieListLoadMoreTests {

    @Test func requestingTwiceLoadsTheNextPageOnce() async {
        let repository = StubMovieRepository()
        await withMovieRepository(repository) {
            let store = makeStore(MovieListState(movieList: .data(value: page(1))))
            let creator = MovieListStateActionCreator<MovieListState>()

            // Like the last cell appearing twice in a row.
            let first = Task { await store.dispatch(creator.movieListMoreRequested()) }
            let second = Task { await store.dispatch(creator.movieListMoreRequested()) }
            await first.value
            await second.value

            #expect(repository.requestedPages == [2])
            #expect(store.state.movieList.value?.results.map(\.id.value) == ["1", "2", "3", "4"])
            #expect(store.state.movieList.value?.currentPage == 2)
            #expect(store.state.isLoadingMore == false)
        }
    }

    @Test func isLoadingMoreIsSetWhileTheRequestIsInFlight() async {
        let repository = StubMovieRepository(delay: .milliseconds(200))
        await withMovieRepository(repository) {
            let store = makeStore(MovieListState(movieList: .data(value: page(1))))
            let creator = MovieListStateActionCreator<MovieListState>()

            let task = Task { await store.dispatch(creator.movieListMoreRequested()) }
            try? await Task.sleep(for: .milliseconds(50))
            #expect(store.state.isLoadingMore)

            await task.value
            #expect(!store.state.isLoadingMore)
        }
    }

    @Test func nextRequestAfterTheFirstFinishesLoadsTheFollowingPage() async {
        let repository = StubMovieRepository(delay: .milliseconds(10))
        await withMovieRepository(repository) {
            let store = makeStore(MovieListState(movieList: .data(value: page(1))))
            let creator = MovieListStateActionCreator<MovieListState>()

            await store.dispatch(creator.movieListMoreRequested())
            await store.dispatch(creator.movieListMoreRequested())

            #expect(repository.requestedPages == [2, 3])
            #expect(store.state.movieList.value?.results.count == 6)
        }
    }

    @Test func doesNotRequestPastTheLastPage() async {
        let repository = StubMovieRepository(delay: .milliseconds(10))
        await withMovieRepository(repository) {
            let store = makeStore(MovieListState(movieList: .data(value: page(3, of: 3))))
            let creator = MovieListStateActionCreator<MovieListState>()

            await store.dispatch(creator.movieListMoreRequested())

            #expect(repository.requestedPages.isEmpty)
            #expect(store.state.isLoadingMore == false)
        }
    }

    @Test func failureClearsTheFlagSoItCanBeRetried() async {
        let failing = StubMovieRepository(delay: .milliseconds(10), failure: NetworkError.server(code: 500))
        let store = makeStore(MovieListState(movieList: .data(value: page(1))))
        let creator = MovieListStateActionCreator<MovieListState>()

        await withMovieRepository(failing) {
            await store.dispatch(creator.movieListMoreRequested())
        }
        #expect(store.state.isLoadingMore == false)
        #expect(store.state.movieList.value?.currentPage == 1)

        let working = StubMovieRepository(delay: .milliseconds(10))
        await withMovieRepository(working) {
            await store.dispatch(creator.movieListMoreRequested())
        }
        #expect(working.requestedPages == [2])
        #expect(store.state.movieList.value?.currentPage == 2)
    }

    @Test func pageArrivingAfterARefreshIsDropped() async {
        let repository = StubMovieRepository(delay: .milliseconds(200))
        await withMovieRepository(repository) {
            // Already on page 4 of 6; loading page 5.
            let store = makeStore(MovieListState(movieList: .data(value: page(4, of: 6))))
            let creator = MovieListStateActionCreator<MovieListState>()

            let loadMore = Task { await store.dispatch(creator.movieListMoreRequested()) }
            try? await Task.sleep(for: .milliseconds(50))

            // Pull to refresh finishes first and resets the list to page 1.
            store.dispatch(MovieListStateAction.movieListReceived(.data(value: page(1, of: 6))))
            await loadMore.value

            // Page 5 is not appended after page 1.
            #expect(store.state.movieList.value?.currentPage == 1)
            #expect(store.state.movieList.value?.results.map(\.id.value) == ["1", "2"])
        }
    }
}

// MARK: - Refresh

/// Records every action that reaches the middleware chain.
@MainActor
private final class ActionLog {
    private(set) var actions: [Redux.Action] = []
    var middleware: Redux.Middleware<MovieListState> {
        { [weak self] _, action in
            self?.actions.append(action)
            return action
        }
    }
}

// Serialized: the repository is injected globally.
@Suite(.serialized)
@MainActor
struct MovieListRefreshTests {

    @Test func refreshingAgainCancelsTheRequestInFlightQuietly() async {
        let repository = StubMovieRepository(delay: .milliseconds(200))
        await withMovieRepository(repository) {
            let log = ActionLog()
            let store = Redux.LocalStore(initialState: MovieListState(),
                                         reducer: MovieListState.reducer,
                                         middleware: [log.middleware, Redux.thunkMiddleware()])
            let creator = MovieListStateActionCreator<MovieListState>()

            let first = Task { await store.dispatch(creator.movieListRequested()) }
            try? await Task.sleep(for: .milliseconds(50))
            await store.dispatch(creator.movieListRequested())
            await first.value

            #expect(repository.requestedPages == [1, 1])
            // One result, and no error for the cancelled request.
            let received = log.actions.filter {
                if case MovieListStateAction.movieListReceived = $0 { return true }
                return false
            }
            #expect(received.count == 1)
            #expect(!log.actions.contains {
                if case ApplicationAction.errorReceived = $0 { return true }
                return false
            })
            #expect(store.state.movieList.value?.currentPage == 1)
        }
    }
}

// MARK: - Policies

@MainActor
struct ThunkPolicyAssignmentTests {

    @Test func requestsThatCanBeRepeatedKeepOnlyTheLatest() {
        #expect(MaintenanceActionCreator<ApplicationState>().maintenanceCheckRequested().policy
                == .cancelInFlight(id: "maintenanceCheck"))
        #expect(MovieListStateActionCreator<MovieListState>().movieListRequested().policy
                == .cancelInFlight(id: "movieList"))
        #expect(MovieDetailStateActionCreator<MovieDetailState>(movieId: MovieId(value: "1")).getMovieDetail().policy
                == .cancelInFlight(id: "movieDetail"))
        let filmography = FilmographyStateActionCreator<FilmographyState>(personId: PersonId(value: "1"), filmographyType: .cast)
        #expect(filmography.getPerson().policy == .cancelInFlight(id: "person"))
        #expect(filmography.getFilmogry().policy == .cancelInFlight(id: "filmography"))
        #expect(AuthenticationStateActionCreator<ApplicationState>().verifyAuthentication().policy
                == .cancelInFlight(id: "verifyAuthentication"))
    }

    @Test func loadMoreStaysConcurrentAndUsesItsStateFlag() {
        // Load more skips via `isLoadingMore`, so it must not cancel a page already loading.
        #expect(MovieListStateActionCreator<MovieListState>().movieListMoreRequested().policy == .concurrent)
    }
}

// MARK: - Reducer

struct MovieListReducerTests {

    @Test func appendsOnlyTheNextPage() {
        let state = MovieListState(movieList: .data(value: page(1)), isLoadingMore: true)

        let skipped = MovieListState.reducer(state, MovieListStateAction.moreMoviesListReceived(page(3)))
        #expect(skipped.movieList.value?.currentPage == 1)
        #expect(skipped.isLoadingMore == false)

        let appended = MovieListState.reducer(state, MovieListStateAction.moreMoviesListReceived(page(2)))
        #expect(appended.movieList.value?.currentPage == 2)
        #expect(appended.movieList.value?.results.count == 4)

        let duplicate = MovieListState.reducer(appended, MovieListStateAction.moreMoviesListReceived(page(2)))
        #expect(duplicate.movieList.value?.results.count == 4)
    }

    @Test func requestedAndFailedToggleTheFlag() {
        let idle = MovieListState(movieList: .data(value: page(1)))
        let loading = MovieListState.reducer(idle, MovieListStateAction.moreMoviesRequested)
        #expect(loading.isLoadingMore)
        #expect(!MovieListState.reducer(loading, MovieListStateAction.moreMoviesFailed).isLoadingMore)
    }

    @Test func shouldLoadDataStopsAtTheLastPage() {
        #expect(page(1, of: 2).shouldLoadData())
        #expect(!page(2, of: 2).shouldLoadData())
        #expect(!MovieList(currentPage: 1, totalPages: 5, results: []).shouldLoadData())
    }
}
