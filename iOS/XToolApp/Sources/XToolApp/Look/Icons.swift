import SwiftUI
import UIKit

extension Octicon {
    fileprivate struct Key: Hashable {
        var icon: Octicon
        var size: CGFloat
    }

    @MainActor fileprivate static var images: [Key: UIImage] = [:]

    /// A template image, because tabs, menus and toolbars only take images.
    @MainActor
    func image(size: CGFloat) -> UIImage {
        // Grows with the text size chosen in iOS Settings, like Apple's symbols.
        let size = UIFontMetrics.default.scaledValue(for: size)
        let key = Key(icon: self, size: size)
        if let image = Self.images[key] { return image }
        let outline = self.outline
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            context.cgContext.scaleBy(x: size / 16, y: size / 16)
            context.cgContext.addPath(outline)
            context.cgContext.fillPath()
        }
        .withBaselineOffset(fromBottom: size * 0.14)
        .withRenderingMode(.alwaysTemplate)
        Self.images[key] = image
        return image
    }

    private var outline: CGPath {
        let result = CGMutablePath()
        let parts = path.split(separator: " ")
        var index = 0
        func point() -> CGPoint {
            defer { index += 2 }
            return CGPoint(x: Double(parts[index]) ?? 0, y: Double(parts[index + 1]) ?? 0)
        }
        while index < parts.count {
            index += 1
            switch parts[index - 1] {
            case "M": result.move(to: point())
            case "L": result.addLine(to: point())
            case "Q":
                let control = point()
                result.addQuadCurve(to: point(), control: control)
            case "C":
                let (first, second) = (point(), point())
                result.addCurve(to: point(), control1: first, control2: second)
            default: result.closeSubpath()
            }
        }
        return result
    }
}

extension Image {
    @MainActor
    init(octicon: Octicon, size: CGFloat = 19) {
        self.init(uiImage: octicon.image(size: size))
    }

    /// For destructive menu items: menus draw their icons in the app's color, even next to red text.
    @MainActor
    init(destructive octicon: Octicon) {
        self.init(uiImage: octicon.image(size: 19).withTintColor(.systemRed, renderingMode: .alwaysOriginal))
    }
}

extension Label where Title == Text, Icon == Image {
    @MainActor
    init(_ title: LocalizedStringKey, octicon: Octicon, size: CGFloat = 19) {
        self.init { Text(title) } icon: { Image(octicon: octicon, size: size) }
    }

    @MainActor
    init(verbatim title: String, octicon: Octicon, size: CGFloat = 19) {
        self.init { Text(title) } icon: { Image(octicon: octicon, size: size) }
    }
}

extension Label where Title == Text, Icon == IconTile {
    @MainActor
    init(_ title: LocalizedStringKey, tile octicon: Octicon, _ color: Color) {
        self.init { Text(title) } icon: { IconTile(octicon: octicon, color: color) }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    @MainActor
    init(
        _ title: LocalizedStringKey, octicon: Octicon, role: ButtonRole? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        self.init(role: role, action: action) { SwiftUI.Label(title, octicon: octicon) }
    }
}

/// A white icon on a colored square, as in GitHub's app.
struct IconTile: View {
    var octicon: Octicon
    var color: Color

    var body: some View {
        Image(octicon: octicon, size: 17)
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color, in: .rect(cornerRadius: 7))
            .accessibilityHidden(true)
    }
}

/// An icon in the color of the text, where lists would make it blue
struct PlainIcon: View {
    var octicon: Octicon

    var body: some View {
        Image(octicon: octicon, size: 21).foregroundStyle(Color.primary)
    }
}

extension Label where Title == Text, Icon == PlainIcon {
    @MainActor
    init(_ title: LocalizedStringKey, plain octicon: Octicon) {
        self.init { Text(title) } icon: { PlainIcon(octicon: octicon) }
    }
}

/// Fills an empty screen.
struct EmptyState: View {
    var title: LocalizedStringKey
    var octicon: Octicon
    var message: LocalizedStringKey?

    init(_ title: LocalizedStringKey, octicon: Octicon, message: LocalizedStringKey? = nil) {
        self.title = title
        self.octicon = octicon
        self.message = message
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, octicon: octicon, size: 44)
        } description: {
            if let message { Text(message) }
        }
    }
}

/// Xcode's icon, from its page in the App Store: it's Apple's, so it doesn't come with this app.
struct XcodeIcon: View {
    @AppStorage("xcode.icon") private var address = ""

    var body: some View {
        AsyncImage(url: URL(string: address)) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            IconTile(octicon: .tools, color: Primer.accentEmphasis)
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
        .task { await find() }
    }

    private func find() async {
        struct Answer: Decodable {
            struct App: Decodable { var artworkUrl512: String? }
            var results: [App]
        }
        guard address.isEmpty, let url = URL(string: "https://itunes.apple.com/lookup?id=497799835") else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        address = (try? JSONDecoder().decode(Answer.self, from: data))?.results.first?.artworkUrl512 ?? ""
    }
}

/// Someone's picture on GitHub. Organizations have square ones there.
struct Avatar: View {
    var url: URL?
    var size: CGFloat = 20
    var isRound = true

    init(url: URL?, size: CGFloat = 20) {
        self.url = url
        self.size = size
    }

    /// For the owner of a repo
    init(owner: String, size: CGFloat, isRound: Bool = true) {
        url = URL(string: "https://github.com/\(owner).png?size=\(Int(size * 3))")
        self.size = size
        self.isRound = isRound
    }

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Primer.neutralEmphasis.overlay {
                Image(octicon: .person, size: size * 0.6).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: isRound ? size / 2 : size / 4))
        .accessibilityHidden(true)
    }
}
