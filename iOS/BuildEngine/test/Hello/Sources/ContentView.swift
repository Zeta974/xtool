import SwiftUI

@Observable final class Counter {
    var value = Int(HelloNumber())
}

struct ContentView: View {
    @State private var counter = Counter()

    var body: some View {
        Button("Hello \(counter.value)") { counter.value += 1 }
            .buttonStyle(.borderedProminent)
    }
}

#Preview { ContentView() }
