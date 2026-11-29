//
//  DeepLinkAction.swift
//  Swift-Redux-Demo
//
//  Created by h.yamaguchi on 2025/08/04.
//

enum DeepLinkAction: Redux.GlobalAction {
    case deepLinkReceived(DeepLink?)
}

struct DeepLinkStateActionCreator<State: Redux.State> {
    func startDeepLink(deepLink: DeepLink?) async -> Redux.ThunkAction<State> {
        Redux.ThunkAction(function: { store, action in
            guard let to = deepLink?.to else { return nil }
            switch to {
            case .movieList:
                store.dispatch(RoutingStateAction.tabSelected(tab: .movie))
            case .watchList:
                store.dispatch(RoutingStateAction.tabSelected(tab: .watchList))
            case .movieDetail(let movieId):
                store.dispatch(RoutingStateAction.tabSelected(tab: .movie))
                store.dispatch(RoutingStateAction.movieListNavigationsChanged([
                    .movieDetail(movieId: movieId)
                ]))
            case .modal:
                store.dispatch(RoutingStateAction.modalShown(ModalItem(routingPath: .debugFirstModel)))
            case .modalNested:
                store.dispatch(
                    RoutingStateAction.modalNavigationsChanged([
                        ModalItem(routingPath: .debugFirstModel),
                        ModalItem(routingPath: .debugFirstModel)
                    ])
                )
            }
            return DeepLinkAction.deepLinkReceived(nil)
        }, className: "\(type(of: self))")
    }
}
