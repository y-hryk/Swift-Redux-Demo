//
//  StateReducerFixTests.swift
//  Swift-Redux-DemoTests
//

import Foundation
import Testing
@testable import Swift_Redux_Demo

struct RoutingStateReducerTests {

    private let reduce = RoutingState.reducer
    private let modal = ModalItem(routingPath: RoutingPath.debugFirstModel, presentationStyle: .fullScreenCover)

    @Test func poppingAnEmptyStackLeavesTheStateUnchanged() {
        let state = RoutingState()

        let movieTab = reduce(state, RoutingStateAction.routePopped)
        #expect(movieTab == state)

        let watchListTab = reduce(
            reduce(state, RoutingStateAction.tabSelected(tab: .watchList)),
            RoutingStateAction.routePopped
        )
        #expect(watchListTab.watchListPaths.isEmpty)
    }

    @Test func dismissingWithNoModalLeavesTheStateUnchanged() {
        let state = RoutingState()
        #expect(reduce(state, RoutingStateAction.modalDismissed) == state)
    }

    @Test func pushThenPopOnlyTouchesTheSelectedTab() {
        var state = RoutingState()
        state = reduce(state, RoutingStateAction.routePushed(.movieList))
        state = reduce(state, RoutingStateAction.routePushed(.watchList))
        #expect(state.movieListPaths == [.movieList, .watchList])
        #expect(state.watchListPaths.isEmpty)

        state = reduce(state, RoutingStateAction.routePopped)
        #expect(state.movieListPaths == [.movieList])

        // Popping more times than pushed stops at empty instead of crashing.
        state = reduce(state, RoutingStateAction.routePopped)
        state = reduce(state, RoutingStateAction.routePopped)
        #expect(state.movieListPaths.isEmpty)
    }

    @Test func showThenDismissModal() {
        var state = reduce(RoutingState(), RoutingStateAction.modalShown(modal))
        #expect(state.modalPaths.count == 1)

        state = reduce(state, RoutingStateAction.modalDismissed)
        state = reduce(state, RoutingStateAction.modalDismissed)
        #expect(state.modalPaths.isEmpty)
    }
}

struct AsyncValueEqualityTests {

    @Test func sameCasesAreEqual() {
        #expect(AsyncValue<Int>.loading == .loading)
        #expect(AsyncValue<Int>.data(value: 1) == .data(value: 1))
        #expect(AsyncValue<Int>.error(error: NetworkError.unauthorized) == .error(error: NetworkError.unauthorized))
        #expect(
            AsyncValue<Int>.error(error: NetworkError.badRequest(code: 400, message: "a"))
                == .error(error: NetworkError.badRequest(code: 400, message: "a"))
        )
        #expect(AsyncValue<Int>.error(error: URLError(.timedOut)) == .error(error: URLError(.timedOut)))
    }

    @Test func differentValuesAreNotEqual() {
        #expect(AsyncValue<Int>.data(value: 1) != .data(value: 2))
        #expect(AsyncValue<Int>.loading != .data(value: 1))
        #expect(AsyncValue<Int>.loading != .error(error: NetworkError.unknown))
        #expect(AsyncValue<Int>.error(error: NetworkError.unauthorized) != .error(error: NetworkError.serviceUnavailable))
        #expect(
            AsyncValue<Int>.error(error: NetworkError.badRequest(code: 400, message: "a"))
                != .error(error: NetworkError.badRequest(code: 400, message: "b"))
        )
        #expect(AsyncValue<Int>.error(error: URLError(.timedOut)) != .error(error: URLError(.notConnectedToInternet)))
    }
}
