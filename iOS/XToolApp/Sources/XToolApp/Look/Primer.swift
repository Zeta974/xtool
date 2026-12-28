import SwiftUI
import UIKit

/// GitHub's own colors, from its design system (https://primer.style/primitives, package @primer/primitives).
/// The names are Primer's. Everything in the app that isn't plain text or background uses these.
enum Primer {
    // For text and icons
    static let accent = color(light: 0x0969DA, dark: 0x4493F8)
    static let success = color(light: 0x1A7F37, dark: 0x3FB950)
    static let attention = color(light: 0x9A6700, dark: 0xD29922)
    static let danger = color(light: 0xD1242F, dark: 0xF85149)
    static let done = color(light: 0x8250DF, dark: 0xAB7DF8)
    static let muted = color(light: 0x59636E, dark: 0x9198A1)

    // Behind white text and icons
    static let accentEmphasis = color(light: 0x0969DA, dark: 0x1F6FEB)
    static let successEmphasis = color(light: 0x1F883D, dark: 0x238636)
    static let attentionEmphasis = color(light: 0x9A6700, dark: 0x9E6A03)
    static let severeEmphasis = color(light: 0xBC4C00, dark: 0xBD561D)
    static let dangerEmphasis = color(light: 0xCF222E, dark: 0xDA3633)
    static let doneEmphasis = color(light: 0x8250DF, dark: 0x8957E5)
    static let neutralEmphasis = color(light: 0x59636E, dark: 0x656C76)

    // Code, as on github.com
    static let codeComment = muted
    static let codeKeyword = color(light: 0xCF222E, dark: 0xFF7B72)
    static let codeString = color(light: 0x0A3069, dark: 0xA5D6FF)
    static let codeConstant = color(light: 0x0550AE, dark: 0x79C0FF)
    static let codeType = color(light: 0x953800, dark: 0xFFA657)
    static let codeFunction = color(light: 0x6639BA, dark: 0xD2A8FF)
    static let codeTag = color(light: 0x116329, dark: 0x7EE787)

    private static func color(light: Int, dark: Int) -> Color {
        Color(UIColor(dynamicProvider: { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }))
    }
}

extension UIColor {
    fileprivate convenience init(hex: Int) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension View {
    /// The one main action of a screen: green, as on GitHub.
    func primaryButton() -> some View {
        buttonStyle(.borderedProminent).tint(Primer.successEmphasis)
    }
}
