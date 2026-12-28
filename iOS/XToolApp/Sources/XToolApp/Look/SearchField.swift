import SwiftUI

/// A search field in the content, for screens where only some of the pages have one.
/// `.searchable` loses its place in the navigation bar when it's switched off and on again.
struct SearchField: View {
    var prompt: LocalizedStringKey
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(octicon: .search, size: 16)
            TextField(prompt, text: $text)
                .focused($isFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(octicon: .xCircleFill, size: 16).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color(.tertiarySystemFill), in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { isFocused = true }
    }
}
