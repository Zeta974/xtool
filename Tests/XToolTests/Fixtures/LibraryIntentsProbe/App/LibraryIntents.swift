import AppIntents
import Foundation

/// Opens the app; one optional entity.
struct OpenBookIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Book"
    static var description = IntentDescription("Opens a book. Without a book, opens the last one read.")
    static var openAppWhenRun = true

    @Parameter(title: "Book")
    var book: BookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$book)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "Done.")
    }
}

/// No parameters and no summary.
struct CloseBookIntent: AppIntent {
    static var title: LocalizedStringResource = "Close Book"
    static var description = IntentDescription("Closes the open book, and keeps the page.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Every parameter type, a default value, and a summary with more parameters below it.
struct AddNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Note"
    static var description = IntentDescription("Adds a note to the open book, or to the book you pick.")

    @Parameter(title: "Page", description: "The page number.")
    var page: Double

    @Parameter(title: "Type", default: .other)
    var kind: NoteKind

    @Parameter(title: "Text")
    var text: String?

    @Parameter(title: "Book", description: "The open book when left empty.")
    var book: BookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Add a \(\.$kind) on page \(\.$page)") {
            \.$text
            \.$book
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "Done.")
    }
}

/// Returns a number, with a parameter.
struct PagesLeftIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Pages Left"
    static var description = IntentDescription("Gives the number of pages left in a book.")

    @Parameter(title: "Book", description: "The open book when left empty.")
    var book: BookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Get the pages left in \(\.$book)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        .result(value: 0, dialog: "Done.")
    }
}

/// Returns a number, without parameters.
struct BookCountIntent: AppIntent {
    static var title: LocalizedStringResource = "Count My Books"
    static var description = IntentDescription("Says how many books you have.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        .result(value: 0, dialog: "Done.")
    }
}

/// A summary with text on both sides of its parameter.
struct ShowOnShelfIntent: AppIntent {
    static var title: LocalizedStringResource = "Show Book on Shelf"
    static var description = IntentDescription("Shows where a book is on the shelf.")
    static var openAppWhenRun = true

    @Parameter(title: "Book", description: "The last book read when left empty.")
    var book: BookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Show \(\.$book) on the shelf")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Two optional texts.
struct NewBookIntent: AppIntent {
    static var title: LocalizedStringResource = "New Book"
    static var description = IntentDescription("Adds a book to Library, with the title you give.")
    static var openAppWhenRun = true

    @Parameter(title: "Title")
    var bookTitle: String?

    @Parameter(title: "Author", description: "Unknown when left empty.")
    var author: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$bookTitle) to the library") {
            \.$author
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Returns a link.
struct BookLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Book Link"
    static var description = IntentDescription("Gives a link to a book.")

    @Parameter(title: "Book", description: "The last book read when left empty.")
    var book: BookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Get the link of \(\.$book)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<URL> {
        .result(value: URL(string: "https://example.com")!)
    }
}
