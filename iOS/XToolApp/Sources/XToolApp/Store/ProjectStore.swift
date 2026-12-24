import Dependencies
import Foundation
import Observation

/// The user's projects, saved as JSON in Application Support.
@MainActor
@Observable
final class ProjectStore {
    private(set) var projects: [Project] = []

    @ObservationIgnored
    private let fileURL: URL

    init(fileURL: URL = ProjectStore.defaultURL) {
        self.fileURL = fileURL
        load()
    }

    nonisolated static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "projects.json")
    }

    var pinned: [Project] { projects.filter(\.pinned) }

    var recent: [Project] {
        projects.filter { !$0.pinned }.sorted { ($0.lastOpenedAt ?? $0.addedAt) > ($1.lastOpenedAt ?? $1.addedAt) }
    }

    func project(id: Project.ID) -> Project? {
        projects.first { $0.id == id }
    }

    func contains(_ fullName: String) -> Bool {
        projects.contains { $0.fullName.caseInsensitiveCompare(fullName) == .orderedSame }
    }

    func add(_ project: Project) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = project
        } else {
            projects.append(project)
        }
        save()
    }

    func update(_ id: Project.ID, _ change: (inout Project) -> Void) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        change(&projects[index])
        save()
    }

    func remove(_ id: Project.ID) {
        projects.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        projects = (try? JSONDecoder().decode([Project].self, from: data)) ?? []
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try JSONEncoder().encode(projects).write(to: fileURL, options: .atomic)
        } catch {
            assertionFailure("Couldn't save projects: \(error)")
        }
    }
}
