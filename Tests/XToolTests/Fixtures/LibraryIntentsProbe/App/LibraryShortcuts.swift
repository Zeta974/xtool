import AppIntents

struct LibraryShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenBookIntent(),
            phrases: [
                "Open a book in \(.applicationName)",
                "Open \(\.$book) in \(.applicationName)",
                "Open my \(.applicationName) book",
            ],
            shortTitle: "Open Book",
            systemImageName: "book.fill"
        )
        AppShortcut(
            intent: CloseBookIntent(),
            phrases: [
                "Close my \(.applicationName) book",
                "Close the book in \(.applicationName)",
            ],
            shortTitle: "Close Book",
            systemImageName: "book.closed"
        )
        AppShortcut(
            intent: AddNoteIntent(),
            phrases: [
                "Add a note in \(.applicationName)",
                "Add a \(\.$kind) in \(.applicationName)",
            ],
            shortTitle: "Add Note",
            systemImageName: "note.text"
        )
        AppShortcut(
            intent: PagesLeftIntent(),
            phrases: [
                "How long is my \(.applicationName) book",
                "Pages left in \(.applicationName)",
            ],
            shortTitle: "Pages Left",
            systemImageName: "sum"
        )
        AppShortcut(
            intent: BookCountIntent(),
            phrases: [
                "How many books do I have in \(.applicationName)",
                "Count my \(.applicationName) books",
            ],
            shortTitle: "My Books",
            systemImageName: "books.vertical"
        )
        AppShortcut(
            intent: ShowOnShelfIntent(),
            phrases: [
                "Show my \(.applicationName) book on the shelf",
                "Find my \(.applicationName) book",
            ],
            shortTitle: "Show on Shelf",
            systemImageName: "square.stack"
        )
        AppShortcut(
            intent: NewBookIntent(),
            phrases: [
                "Add a book in \(.applicationName)",
                "New \(.applicationName) book",
            ],
            shortTitle: "New Book",
            systemImageName: "plus"
        )
        AppShortcut(
            intent: BookLinkIntent(),
            phrases: [
                "Get my \(.applicationName) book link",
                "Share my \(.applicationName) book",
            ],
            shortTitle: "Book Link",
            systemImageName: "link"
        )
    }
}
