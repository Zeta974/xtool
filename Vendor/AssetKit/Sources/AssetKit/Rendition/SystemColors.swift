import Foundation

/// The value actool stores beside a system color reference. CoreUI resolves
/// the name at run time (so the color follows light/dark and accessibility
/// settings like UIKit's own), and keeps these components as a fallback.
/// Values come from actool's output (Xcode 26.6): they are 32-bit floats,
/// in gray gamma 2.2 (id 2) or sRGB (id 1), as actool writes them.
enum SystemColors {
    struct Fallback: Sendable {
        var colorSpaceID: UInt32
        var components: [Double]
    }

    static func fallback(for name: String) -> Fallback {
        if let known = table[name] { return known }
        // Not in actool's table as far as we know: keep the name (it's what
        // the app uses) with labelColor's value.
        return Fallback(colorSpaceID: 2, components: [0, 1])
    }

    private static func gray(_ white: Float, _ alpha: Float = 1) -> Fallback {
        Fallback(colorSpaceID: 2, components: [Double(white), Double(alpha)])
    }

    private static func srgb(_ r: Float, _ g: Float, _ b: Float, _ a: Float = 1) -> Fallback {
        Fallback(colorSpaceID: 1, components: [Double(r), Double(g), Double(b), Double(a)])
    }

    static let table: [String: Fallback] = [
        "labelColor": gray(0),
        "systemTealColor": srgb(0, 0.765, 0.816),
    ]
}
