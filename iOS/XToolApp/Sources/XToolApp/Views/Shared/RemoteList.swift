import SwiftUI

/// Loads a list from GitHub with pull-to-refresh and an error row.
struct RemoteList<Item: Identifiable & Sendable, Rows: View>: View {
    var title: LocalizedStringKey
    var empty: LocalizedStringKey
    var octicon: Octicon
    /// Loads again when this changes.
    var key: String = ""
    var load: () async throws -> [Item]
    @ViewBuilder var rows: ([Item]) -> Rows

    @State private var items: [Item] = []
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        List {
            if let error {
                ErrorRow(message: error) { await reload() }
            }
            rows(items)
        }
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView()
            } else if !isLoading && items.isEmpty && error == nil {
                EmptyState(empty, octicon: octicon)
            }
        }
        .navigationTitle(title)
        .task(id: key) {
            items = []
            await reload()
        }
        .refreshable { await reload() }
    }

    private func reload() async {
        isLoading = true
        do {
            let loaded = try await load()
            guard !Task.isCancelled else { return }
            items = loaded
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

/// A row that opens a page on GitHub. A plain Link would draw all of its text in the link color.
struct PageLink<Content: View>: View {
    var url: URL
    @ViewBuilder var content: Content

    var body: some View {
        Link(destination: url) {
            content
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
