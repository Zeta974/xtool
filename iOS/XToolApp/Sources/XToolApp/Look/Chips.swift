import SwiftUI

/// A row of buttons and menus that scrolls sideways when it doesn't fit, so nothing is ever squeezed
/// or drawn over something else. Goes at the top of a screen with `.safeAreaBar(edge: .top)`.
struct ChipBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) { content }
                .padding(.horizontal)
                .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

private struct Chip: View {
    var title: String
    var octicon: Octicon?
    var isOn: Bool
    var opensMenu = false

    var body: some View {
        HStack(spacing: 6) {
            if let octicon { Image(octicon: octicon, size: 14) }
            Text(title).lineLimit(1)
            if opensMenu { Image(octicon: .chevronDown, size: 12) }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(isOn ? Color.white : Color.primary)
        .padding(.horizontal, 13)
        .frame(minHeight: 34)
        .fixedSize()
        .glassEffect(isOn ? .regular.tint(Primer.accentEmphasis).interactive() : .regular.interactive(), in: .capsule)
        .contentShape(.capsule)
    }
}

struct ChipOption<Value: Hashable>: Identifiable {
    var value: Value
    var title: String
    var octicon: Octicon?
    var id: Value { value }

    init(_ value: Value, _ title: String, _ octicon: Octicon? = nil) {
        self.value = value
        self.title = title
        self.octicon = octicon
    }
}

/// A button in a ``ChipBar`` that does something.
struct ChipButton: View {
    var title: String
    var octicon: Octicon?
    var action: () -> Void

    var body: some View {
        Button(action: action) { Chip(title: title, octicon: octicon, isOn: false) }
            .buttonStyle(.plain)
    }
}

/// One button for each option, for a few options that should all be in sight.
struct ChipPicker<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [ChipOption<Value>]

    var body: some View {
        ForEach(options) { option in
            Button {
                selection = option.value
            } label: {
                Chip(title: option.title, octicon: option.octicon, isOn: selection == option.value)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection == option.value ? .isSelected : [])
        }
    }
}

/// A button that opens a menu with the options and shows the chosen one.
struct ChipMenu<Value: Hashable>: View {
    var title: LocalizedStringKey
    @Binding var selection: Value
    var options: [ChipOption<Value>]
    var octicon: Octicon?
    /// The option that doesn't filter anything; any other one is highlighted.
    var neutral: Value?

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options) { Text($0.title).tag($0.value) }
            }
            .pickerStyle(.inline)
        } label: {
            Chip(
                title: options.first { $0.value == selection }?.title ?? "",
                octicon: octicon, isOn: neutral != nil && selection != neutral, opensMenu: true
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
    }
}
