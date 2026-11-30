//
//  StateReducerFixTests.swift
//  Swift-Redux-DemoTests
//

import Foundation
import Testing
@testable import Swift_Redux_Demo

struct RoutingStateReducerTests {

    private static let modal = ModalItem(routingPath: RoutingPath.debugFirstModel, presentationStyle: .fullScreenCover)

    struct RoutingTestCase: TestCase {
        let purpose: String
        /// Applied in order, starting from `RoutingState()`.
        let actions: [RoutingStateAction]
        let expected: RoutingState
    }

    @Test("画面遷移の Action を順に適用すると、期待した State になる", arguments: [
        RoutingTestCase(
            purpose: "映画タブで、空のときに戻っても変わらない",
            actions: [.routePopped],
            expected: RoutingState()
        ),
        RoutingTestCase(
            purpose: "Watch List タブで、空のときに戻っても変わらない",
            actions: [.tabSelected(tab: .watchList), .routePopped],
            expected: RoutingState(selecedTab: .watchList, movieListPaths: [], watchListPaths: [], modalPaths: [])
        ),
        RoutingTestCase(
            purpose: "モーダルがないときに閉じても変わらない",
            actions: [.modalDismissed],
            expected: RoutingState()
        ),
        RoutingTestCase(
            purpose: "画面を追加すると、選択中のタブにだけ追加される",
            actions: [.routePushed(.movieList), .routePushed(.watchList)],
            expected: RoutingState(
                selecedTab: .movie, movieListPaths: [.movieList, .watchList], watchListPaths: [], modalPaths: [])
        ),
        RoutingTestCase(
            purpose: "戻ると、最後に追加した画面だけがなくなる",
            actions: [.routePushed(.movieList), .routePushed(.watchList), .routePopped],
            expected: RoutingState(
                selecedTab: .movie, movieListPaths: [.movieList], watchListPaths: [], modalPaths: [])
        ),
        RoutingTestCase(
            purpose: "追加した数より多く戻っても、クラッシュせず空になる",
            actions: [.routePushed(.movieList), .routePushed(.watchList), .routePopped, .routePopped, .routePopped],
            expected: RoutingState()
        ),
        RoutingTestCase(
            purpose: "モーダルを表示すると、1 件追加される",
            actions: [.modalShown(modal)],
            expected: RoutingState(selecedTab: .movie, movieListPaths: [], watchListPaths: [], modalPaths: [modal])
        ),
        RoutingTestCase(
            purpose: "表示した数より多くモーダルを閉じても、クラッシュせず空になる",
            actions: [.modalShown(modal), .modalDismissed, .modalDismissed],
            expected: RoutingState()
        ),
    ])
    func actionsLeadToTheExpectedState(testCase: RoutingTestCase) {
        let state = testCase.actions.reduce(RoutingState()) { RoutingState.reducer($0, $1) }
        #expect(state == testCase.expected)
    }
}

struct AsyncValueEqualityTests {

    struct EqualityTestCase: TestCase {
        let purpose: String
        let lhs: AsyncValue<Int>
        let rhs: AsyncValue<Int>
        let expected: Bool
    }

    @Test("AsyncValue は、case と中の値がどちらも同じときだけ等しい", arguments: [
        EqualityTestCase(
            purpose: "loading どうしは等しい",
            lhs: .loading, rhs: .loading, expected: true
        ),
        EqualityTestCase(
            purpose: "data の値が同じなら等しい",
            lhs: .data(value: 1), rhs: .data(value: 1), expected: true
        ),
        EqualityTestCase(
            purpose: "error の種類が同じなら等しい",
            lhs: .error(error: NetworkError.unauthorized),
            rhs: .error(error: NetworkError.unauthorized),
            expected: true
        ),
        EqualityTestCase(
            purpose: "error の種類と付随する値が同じなら等しい",
            lhs: .error(error: NetworkError.badRequest(code: 400, message: "a")),
            rhs: .error(error: NetworkError.badRequest(code: 400, message: "a")),
            expected: true
        ),
        EqualityTestCase(
            purpose: "URLError のコードが同じなら等しい",
            lhs: .error(error: URLError(.timedOut)),
            rhs: .error(error: URLError(.timedOut)),
            expected: true
        ),
        EqualityTestCase(
            purpose: "data の値が違えば等しくない",
            lhs: .data(value: 1), rhs: .data(value: 2), expected: false
        ),
        EqualityTestCase(
            purpose: "loading と data は等しくない",
            lhs: .loading, rhs: .data(value: 1), expected: false
        ),
        EqualityTestCase(
            purpose: "loading と error は等しくない",
            lhs: .loading, rhs: .error(error: NetworkError.unknown), expected: false
        ),
        EqualityTestCase(
            purpose: "error の種類が違えば等しくない",
            lhs: .error(error: NetworkError.unauthorized),
            rhs: .error(error: NetworkError.serviceUnavailable),
            expected: false
        ),
        EqualityTestCase(
            purpose: "error の付随する値が違えば等しくない",
            lhs: .error(error: NetworkError.badRequest(code: 400, message: "a")),
            rhs: .error(error: NetworkError.badRequest(code: 400, message: "b")),
            expected: false
        ),
        EqualityTestCase(
            purpose: "URLError のコードが違えば等しくない",
            lhs: .error(error: URLError(.timedOut)),
            rhs: .error(error: URLError(.notConnectedToInternet)),
            expected: false
        ),
    ])
    func equalityComparesTheCaseAndItsValue(testCase: EqualityTestCase) {
        #expect((testCase.lhs == testCase.rhs) == testCase.expected)
    }
}
