//
//  DetailErrorStateTests.swift
//  Swift-Redux-DemoTests
//

import Foundation
import Testing
@testable import Swift_Redux_Demo

/// Fails while `failure` is set, otherwise serves the previews. Optionally waits first.
private final class StubDetailRepository: MovieRepository, PersonRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var _failure: Error?
    private let delay: Duration

    init(failure: Error?, delay: Duration = .zero) {
        self._failure = failure
        self.delay = delay
    }

    var failure: Error? {
        get { lock.lock(); defer { lock.unlock() }; return _failure }
        set { lock.lock(); defer { lock.unlock() }; _failure = newValue }
    }

    private func respond<T>(_ value: T) async throws -> T {
        try await Task.sleep(for: delay)
        if let failure { throw failure }
        return value
    }

    func getMovieDetail(movieId: MovieId) async throws -> MovieDetail { try await respond(.preview()) }
    func getPerson(personId: PersonId) async throws -> Person { try await respond(.preview()) }
    func getFilmogry(personId: PersonId, type: FilmographyType) async throws -> Filmography {
        try await respond(.preview())
    }

    func getMovieTopRated(page: Int?) async throws -> MovieList { fatalError("unused") }
    func getBackdrpos(movieId: MovieId) async throws -> [Backdrop] { fatalError("unused") }
    func getCreditList(movieId: MovieId) async throws -> CreditList { fatalError("unused") }
    func getReviews(movieId: MovieId) async throws -> ReviewList { fatalError("unused") }
}

@MainActor
private func withRepository(_ repository: StubDetailRepository, _ body: () async -> Void) async {
    let originalMovie = InjectedValues[\.movieRepository]
    let originalPerson = InjectedValues[\.personRepository]
    InjectedValues[\.movieRepository] = repository
    InjectedValues[\.personRepository] = repository
    await body()
    InjectedValues[\.movieRepository] = originalMovie
    InjectedValues[\.personRepository] = originalPerson
}

private extension AsyncValue {
    var isError: Bool { if case .error = self { true } else { false } }
    var isLoading: Bool { if case .loading = self { true } else { false } }
}

// Serialized: the repositories are injected globally.
@Suite(.serialized)
@MainActor
struct DetailErrorStateTests {

    @Test("映画詳細の取得に失敗するとエラーになり、再試行で成功するとデータが入る")
    func movieDetailFailureShowsTheErrorAndRetryRecovers() async {
        let repository = StubDetailRepository(failure: NetworkError.server(code: 500))
        await withRepository(repository) {
            let movieId = MovieId(value: "1")
            let store = Redux.LocalStore(initialState: MovieDetailState.fromId(movieId: movieId),
                                         reducer: MovieDetailState.reducer, middleware: [Redux.thunkMiddleware()])
            let creator = MovieDetailStateActionCreator<MovieDetailState>(movieId: movieId)

            await store.dispatch(creator.getMovieDetail())
            #expect(store.state.movie.isError)

            repository.failure = nil
            await store.dispatch(creator.getMovieDetail())
            #expect(store.state.movie.value == MovieDetail.preview())
        }
    }

    @Test("人物と出演作品の取得に失敗するとエラーになり、再試行で成功するとデータが入る")
    func personFailureShowsTheErrorAndRetryRecovers() async {
        let repository = StubDetailRepository(failure: NetworkError.server(code: 500))
        await withRepository(repository) {
            let personId = PersonId(value: "1")
            let store = Redux.LocalStore(initialState: FilmographyState(personId: personId, type: .cast),
                                         reducer: FilmographyState.reducer, middleware: [Redux.thunkMiddleware()])
            let creator = FilmographyStateActionCreator<FilmographyState>(personId: personId, filmographyType: .cast)

            await store.dispatch(creator.getPerson())
            await store.dispatch(creator.getFilmogry())
            #expect(store.state.person.isError)
            #expect(store.state.filmography.isError)

            repository.failure = nil
            await store.dispatch(creator.getPerson())
            await store.dispatch(creator.getFilmogry())
            #expect(store.state.person.value == Person.preview())
            #expect(store.state.filmography.value == Filmography.preview())
        }
    }

    @Test("エラーからの再試行中は、読み込み中になる")
    func retryShowsLoadingWhileItRuns() async {
        let repository = StubDetailRepository(failure: nil, delay: .milliseconds(200))
        await withRepository(repository) {
            let movieId = MovieId(value: "1")
            var failed = MovieDetailState.fromId(movieId: movieId)
            failed.movie = .error(error: NetworkError.server(code: 500))
            let store = Redux.LocalStore(initialState: failed, reducer: MovieDetailState.reducer, middleware: [Redux.thunkMiddleware()])
            let creator = MovieDetailStateActionCreator<MovieDetailState>(movieId: movieId)

            let retry = Task { await store.dispatch(creator.getMovieDetail()) }
            try? await Task.sleep(for: .milliseconds(50))
            #expect(store.state.movie.isLoading)

            await retry.value
            #expect(store.state.movie.value != nil)
        }
    }

    @Test("取得に失敗すると、トースト用のエラーが 1 回だけ dispatch される")
    func failureStillReportsTheErrorForTheToast() async {
        let repository = StubDetailRepository(failure: NetworkError.server(code: 500))
        await withRepository(repository) {
            var reported = 0
            let countErrors: Redux.Middleware<MovieDetailState> = { _, action in
                if case ApplicationAction.errorReceived = action { reported += 1 }
                return action
            }
            let movieId = MovieId(value: "1")
            let store = Redux.LocalStore(initialState: MovieDetailState.fromId(movieId: movieId),
                                         reducer: MovieDetailState.reducer, middleware: [Redux.thunkMiddleware(), countErrors])

            await store.dispatch(MovieDetailStateActionCreator<MovieDetailState>(movieId: movieId).getMovieDetail())
            #expect(reported == 1)
        }
    }
}
