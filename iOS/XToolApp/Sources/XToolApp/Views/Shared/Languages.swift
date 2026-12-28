import SwiftUI

extension Color {
    /// The color GitHub shows a programming language in
    init(language: String) {
        self = Color(hex: LanguageColors.all[language]) ?? Primer.neutralEmphasis
    }
}

/// A language with its colored dot, and how much of the code it is
struct LanguageTag: View {
    var name: String
    var share: Double?

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Color(language: name)).frame(width: 10, height: 10)
            Text(name)
            if let share { Text(share, format: .percent.precision(.fractionLength(1))) }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// How much of the code is in each language, in GitHub's colors.
struct LanguageBar: View {
    var languages: [(name: String, share: Double)]

    private var shown: [(name: String, share: Double)] { Array(languages.prefix(6)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(shown, id: \.name) { language in
                        Color(language: language.name)
                            .frame(width: max(2, (geometry.size.width - 12) * language.share))
                    }
                    Primer.neutralEmphasis.opacity(0.4)
                }
            }
            .frame(height: 8)
            .clipShape(.capsule)
            .accessibilityHidden(true)
            HStack(spacing: 14) {
                ForEach(shown.prefix(3), id: \.name) { language in
                    LanguageTag(name: language.name, share: language.share)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
