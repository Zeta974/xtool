import AppIntents
import Foundation

struct BookEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Book")
    static var defaultQuery = BookQuery()

    var id: String
    var title: String
    var author: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(author)")
    }
}

struct BookQuery: EntityStringQuery {
    func entities(for identifiers: [BookEntity.ID]) async throws -> [BookEntity] {
        []
    }

    func entities(matching string: String) async throws -> [BookEntity] {
        []
    }

    func suggestedEntities() async throws -> [BookEntity] {
        []
    }
}

enum NoteKind: String, AppEnum {
    case quote, question, other

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Note type")
    static var caseDisplayRepresentations: [NoteKind: DisplayRepresentation] = [
        .quote: "Quote",
        .question: "Question",
        .other: "Other",
    ]
}
