import Kingfisher
import Note
import OrderedCollections
import SwiftUI

struct ContentView: View {
    @State private var imageResult: Bool?

    private let imageURL = URL(string: "https://raw.githubusercontent.com/onevcat/Kingfisher/master/images/logo.png")
    // An ordered set drops the second 3 and keeps the order.
    private let numbers = OrderedSet([3, 1, 3, 2])

    var body: some View {
        List {
            Section("Package from GitHub") {
                CheckRow(title: "swift-collections: \(numbers.map(String.init).joined(separator: ", "))",
                         isRight: Array(numbers) == [3, 1, 2])
            }
            Section("Package in the project, with a file") {
                CheckRow(title: readNote() ?? "File not found", isRight: readNote() != nil)
            }
            Section("Package that draws") {
                CheckRow(title: "Kingfisher loads its logo", isRight: imageResult)
                KFImage(imageURL)
                    .onSuccess { _ in imageResult = true }
                    .onFailure { _ in imageResult = false }
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 120)
            }
        }
    }
}

struct CheckRow: View {
    var title: String
    /// Not known yet if nil
    var isRight: Bool?

    var body: some View {
        Label(title, systemImage: isRight.map { $0 ? "checkmark.circle.fill" : "xmark.circle.fill" } ?? "clock")
            .foregroundStyle(isRight.map { $0 ? .green : .red } ?? .secondary)
    }
}

#Preview { ContentView() }
