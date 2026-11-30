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

    @Test("追加読み込みを続けて 2 回要求しても、次のページは 1 回だけ読み込む")
    func requestingTwiceLoadsTheNextPageOnce() async {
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

    @Test("追加読み込みの間だけ、読み込み中のフラグが立つ")
    func isLoadingMoreIsSetWhileTheRequestIsInFlight() async {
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

    struct LoadMoreTestCase: TestCase {
        struct Expected {
            let requestedPages: [Int]
            let movieCount: Int
        }

        let purpose: String
        let initialPage: Int
        /// Each request starts after the previous one has finished.
        let requestCount: Int
        let expected: Expected
    }

    // Every case has 3 pages of 2 movies.
    @Test("追加読み込みでは、次のページがある間だけ順に読み込む", arguments: [
        LoadMoreTestCase(
            purpose: "前の読み込みが終わってから要求すると、その次のページを読み込む",
            initialPage: 1,
            requestCount: 2,
            expected: .init(requestedPages: [2, 3], movieCount: 6)
        ),
        LoadMoreTestCase(
            purpose: "最後のページでは、読み込まない",
            initialPage: 3,
            requestCount: 1,
            expected: .init(requestedPages: [], movieCount: 2)
        ),
    ])
    func loadsFollowingPagesUntilTheLast(testCase: LoadMoreTestCase) async {
        let repository = StubMovieRepository(delay: .milliseconds(10))
        await withMovieRepository(repository) {
            let store = makeStore(MovieListState(movieList: .data(value: page(testCase.initialPage))))
            let creator = MovieListStateActionCreator<MovieListState>()

            for _ in 0..<testCase.requestCount {
                await store.dispatch(creator.movieListMoreRequested())
            }

            #expect(repository.requestedPages == testCase.expected.requestedPages)
            #expect(store.state.movieList.value?.results.count == testCase.expected.movieCount)
            #expect(store.state.isLoadingMore == false)
        }
    }

    @Test("追加読み込みに失敗してもフラグが戻り、もう一度読み込める")
    func failureClearsTheFlagSoItCanBeRetried() async {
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

    @Test("一覧の更新後に届いた古い追加ページは、一覧に追加されない")
    func pageArrivingAfterARefreshIsDropped() async {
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

    @Test("一覧を続けて更新すると前の取得はキャンセルされ、エラーは出ない")
    func refreshingAgainCancelsTheRequestInFlightQuietly() async {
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

    struct PolicyTestCase: TestCase {
        let purpose: String
        let makePolicy: @MainActor @Sendable () -> Redux.ThunkPolicy
        let expected: Redux.ThunkPolicy
    }

    @Test("各 Thunk に、用途に合った ThunkPolicy が指定されている", arguments: [
        PolicyTestCase(
            purpose: "メンテナンスの確認は、最新の要求だけを残す",
            makePolicy: { MaintenanceActionCreator<ApplicationState>().maintenanceCheckRequested().policy },
            expected: .cancelInFlight(id: "maintenanceCheck")
        ),
        PolicyTestCase(
            purpose: "映画一覧の取得は、最新の要求だけを残す",
            makePolicy: { MovieListStateActionCreator<MovieListState>().movieListRequested().policy },
            expected: .cancelInFlight(id: "movieList")
        ),
        PolicyTestCase(
            purpose: "映画詳細の取得は、最新の要求だけを残す",
            makePolicy: {
                MovieDetailStateActionCreator<MovieDetailState>(movieId: MovieId(value: "1")).getMovieDetail().policy
            },
            expected: .cancelInFlight(id: "movieDetail")
        ),
        PolicyTestCase(
            purpose: "人物の取得は、最新の要求だけを残す",
            makePolicy: {
                FilmographyStateActionCreator<FilmographyState>(
                    personId: PersonId(value: "1"), filmographyType: .cast).getPerson().policy
            },
            expected: .cancelInFlight(id: "person")
        ),
        PolicyTestCase(
            purpose: "出演作品の取得は、最新の要求だけを残す",
            makePolicy: {
                FilmographyStateActionCreator<FilmographyState>(
                    personId: PersonId(value: "1"), filmographyType: .cast).getFilmogry().policy
            },
            expected: .cancelInFlight(id: "filmography")
        ),
        PolicyTestCase(
            purpose: "認証の確認は、最新の要求だけを残す",
            makePolicy: { AuthenticationStateActionCreator<ApplicationState>().verifyAuthentication().policy },
            expected: .cancelInFlight(id: "verifyAuthentication")
        ),
        // Load more skips via `isLoadingMore`, so it must not cancel a page already loading.
        PolicyTestCase(
            purpose: "追加読み込みは、読み込み中のページをキャンセルしない",
            makePolicy: { MovieListStateActionCreator<MovieListState>().movieListMoreRequested().policy },
            expected: .concurrent
        ),
    ])
    func thunkUsesTheExpectedPolicy(testCase: PolicyTestCase) {
        #expect(testCase.makePolicy() == testCase.expected)
    }
}

// MARK: - Reducer

struct MovieListReducerTests {

    struct AppendPageTestCase: TestCase {
        struct Expected {
            let currentPage: Int
            let movieIDs: [String]
        }

        let purpose: String
        /// Received in order, starting from page 1 with `isLoadingMore` set.
        let receivedPages: [Int]
        let expected: Expected
    }

    @Test("追加読み込みの結果は、次のページのときだけ一覧に追加される", arguments: [
        AppendPageTestCase(
            purpose: "次のページなら追加される",
            receivedPages: [2],
            expected: .init(currentPage: 2, movieIDs: ["1", "2", "3", "4"])
        ),
        AppendPageTestCase(
            purpose: "ページが飛んでいたら追加されない",
            receivedPages: [3],
            expected: .init(currentPage: 1, movieIDs: ["1", "2"])
        ),
        AppendPageTestCase(
            purpose: "同じページを 2 回受け取っても、2 回目は追加されない",
            receivedPages: [2, 2],
            expected: .init(currentPage: 2, movieIDs: ["1", "2", "3", "4"])
        ),
    ])
    func appendsOnlyTheNextPage(testCase: AppendPageTestCase) {
        let initial = MovieListState(movieList: .data(value: page(1)), isLoadingMore: true)

        let state = testCase.receivedPages.reduce(initial) {
            MovieListState.reducer($0, MovieListStateAction.moreMoviesListReceived(page($1)))
        }

        #expect(state.movieList.value?.currentPage == testCase.expected.currentPage)
        #expect(state.movieList.value?.results.map(\.id.value) == testCase.expected.movieIDs)
        #expect(state.isLoadingMore == false)
    }

    struct LoadingFlagTestCase: TestCase {
        let purpose: String
        let isLoadingMore: Bool
        let action: MovieListStateAction
        let expected: Bool
    }

    @Test("追加読み込みの開始と失敗で、読み込み中のフラグが切り替わる", arguments: [
        LoadingFlagTestCase(
            purpose: "開始すると、読み込み中になる",
            isLoadingMore: false,
            action: .moreMoviesRequested,
            expected: true
        ),
        LoadingFlagTestCase(
            purpose: "失敗すると、読み込み中ではなくなる",
            isLoadingMore: true,
            action: .moreMoviesFailed,
            expected: false
        ),
    ])
    func requestedAndFailedToggleTheFlag(testCase: LoadingFlagTestCase) {
        let state = MovieListState(movieList: .data(value: page(1)), isLoadingMore: testCase.isLoadingMore)
        #expect(MovieListState.reducer(state, testCase.action).isLoadingMore == testCase.expected)
    }

    struct ShouldLoadDataTestCase: TestCase {
        let purpose: String
        let movieList: MovieList
        let expected: Bool
    }

    @Test("次のページを読み込むかどうかを判定する", arguments: [
        ShouldLoadDataTestCase(
            purpose: "次のページがあれば読み込む",
            movieList: page(1, of: 2),
            expected: true
        ),
        ShouldLoadDataTestCase(
            purpose: "最後のページなら読み込まない",
            movieList: page(2, of: 2),
            expected: false
        ),
        ShouldLoadDataTestCase(
            purpose: "一覧が空なら読み込まない",
            movieList: MovieList(currentPage: 1, totalPages: 5, results: []),
            expected: false
        ),
    ])
    func shouldLoadDataStopsAtTheLastPage(testCase: ShouldLoadDataTestCase) {
        #expect(testCase.movieList.shouldLoadData() == testCase.expected)
    }
}
