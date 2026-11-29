//
//  FilmographyStateAction.swift
//  MovieAppDemo
//
//  Created by h.yamaguchi on 2024/09/29.
//

import Foundation

enum FilmographyStateAction: Redux.Action {
    case didReceivePerson(AsyncValue<Person>)
    case didReceiveFilmography(AsyncValue<Filmography>)
}

struct FilmographyStateActionCreator<State: Redux.State> {
    @Injected(\.personRepository) private var personRepository: PersonRepository
    private let personId: PersonId
    private let filmographyType: FilmographyType
    
    init(personId: PersonId, filmographyType: FilmographyType) {
        self.personId = personId
        self.filmographyType = filmographyType
    }
    
    /// Only the latest request counts (first load, retry).
    ///
    /// Shows loading when it starts (so a retry replaces the error view) and the result or
    /// the error when it ends, so the error view's retry button can appear.
    func getPerson() async -> Redux.ThunkAction<State> {
        Redux.ThunkAction(policy: .cancelInFlight(id: "person"), function: { store, action in
            store.dispatch(FilmographyStateAction.didReceivePerson(.loading))
            do {
                let person = try await personRepository.getPerson(personId: personId)
                return FilmographyStateAction.didReceivePerson(.data(value: person))
            } catch let error {
                store.dispatch(ApplicationAction.errorReceived(error))
                return FilmographyStateAction.didReceivePerson(.error(error: error))
            }
        }, className: "\(type(of: self))")
    }
    
    /// Only the latest request counts. Ends with the result or the error.
    func getFilmogry() async -> Redux.ThunkAction<State> {
        Redux.ThunkAction(policy: .cancelInFlight(id: "filmography"), function: { store, action in
            do {
                let filmogry = try await personRepository.getFilmogry(personId: personId, type: filmographyType)
                return FilmographyStateAction.didReceiveFilmography(.data(value: filmogry))
            } catch let error {
                store.dispatch(ApplicationAction.errorReceived(error))
                return FilmographyStateAction.didReceiveFilmography(.error(error: error))
            }
        }, className: "\(type(of: self))")
    }
}
