import CoreData
import SwiftUI

@main
struct ProbeApp: App {
    let container: NSPersistentContainer = {
        let container = NSPersistentContainer(name: "Model")
        container.loadPersistentStores { _, error in
            if let error { print("Core Data probe: \(error)") }
        }
        return container
    }()

    var body: some Scene {
        WindowGroup {
            Text(summary())
        }
    }

    /// Uses each generated class, so the app only compiles when codegen ran.
    private func summary() -> String {
        let context = container.viewContext
        let item = Item(context: context)
        item.name = "Probe"
        item.count = 3
        item.identifier = UUID()
        let tag = Tag(context: context)
        tag.title = "First"
        item.addToTags(tag)
        let note = Note(context: context)
        note.text = "Hello"
        note.item = item
        let request: NSFetchRequest<Item> = Item.fetchRequest()
        let items = (try? context.fetch(request)) ?? []
        return "Core Data probe: \(items.count) item(s), \(item.tags?.count ?? 0) tag(s)"
    }
}
