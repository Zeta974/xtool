import Foundation

/// The value actool stores beside a system color reference. CoreUI resolves
/// the name at run time (so the color follows light/dark and accessibility
/// settings like UIKit's own), and keeps these components as a fallback.
///
/// The table is actool's (Xcode 26.6), read from the SystemColorProbe test
/// app's reference build by
/// Tests/XToolTests/Fixtures/SystemColorProbe/scripts/system-colors-from-assetutil.py.
/// actool keeps one value per appearance, in the colorspace UIKit defines the
/// color in, as 32-bit floats.
enum SystemColors {
    struct Fallback: Sendable, Equatable {
        var colorSpaceID: UInt32
        var components: [Double]
    }

    /// One value per appearance: Any (also Light), Dark, High Contrast and
    /// Dark High Contrast.
    struct Variants: Sendable {
        var any: Fallback
        var dark: Fallback
        var highContrast: Fallback
        var darkHighContrast: Fallback
    }

    /// What actool stores for a name it doesn't know, for every appearance
    /// (it warns "Unable to find iOS system color named ..."): sRGB
    /// 0.567, 0.464, 1, 1, as doubles. Covers UIKit's fixed colors such as
    /// blackColor and redColor, which actool has no entry for either.
    static let unknown = Fallback(colorSpaceID: 1, components: [0.567, 0.464, 1, 1])

    static func fallback(for name: String, appearances: [Appearance]) -> Fallback {
        guard let variants = table[name] else { return unknown }
        let dark = appearances.contains { $0.appearance == "luminosity" && $0.value == "dark" }
        let highContrast = appearances.contains { $0.appearance == "contrast" && $0.value == "high" }
        switch (dark, highContrast) {
        case (false, false): return variants.any
        case (true, false): return variants.dark
        case (false, true): return variants.highContrast
        case (true, true): return variants.darkHighContrast
        }
    }

    private static func c(_ colorSpaceID: UInt32, _ components: [Float]) -> Fallback {
        Fallback(colorSpaceID: colorSpaceID, components: components.map(Double.init))
    }

    // swiftlint:disable:next identifier_name
    private static func V(_ any: Fallback, _ dark: Fallback, _ hc: Fallback, _ darkHC: Fallback) -> Variants {
        Variants(any: any, dark: dark, highContrast: hc, darkHighContrast: darkHC)
    }

    // Generated: colorspace ids 1 sRGB, 2 gray gamma 2.2, 4 extended sRGB, 6 extended gray.
    static let table: [String: Variants] = [
        "darkTextColor": V(c(6, [0, 1]), c(6, [0, 1]), c(6, [0, 1]), c(6, [0, 1])),
        "labelColor": V(c(2, [0, 1]), c(2, [1, 1]), c(2, [0, 1]), c(2, [1, 1])),
        "lightTextColor": V(c(6, [1, 0.6]), c(6, [1, 0.6]), c(6, [1, 0.6]), c(6, [1, 0.6])),
        "linkColor": V(c(4, [0, 0.478, 1, 1]), c(4, [0.035, 0.518, 1, 1]), c(4, [0, 0.478, 1, 1]), c(4, [0.035, 0.518, 1, 1])),
        "opaqueSeparatorColor": V(c(4, [0.776, 0.776, 0.784, 1]), c(4, [0.22, 0.22, 0.227, 1]), c(4, [0.776, 0.776, 0.784, 1]), c(4, [0.22, 0.22, 0.227, 1])),
        "placeholderTextColor": V(c(1, [0.235, 0.235, 0.263, 0.298]), c(1, [0.922, 0.922, 0.961, 0.298]), c(1, [0.235, 0.235, 0.263, 0.698]), c(1, [0.922, 0.922, 0.961, 0.549])),
        "quaternaryLabelColor": V(c(1, [0.235, 0.235, 0.263, 0.176]), c(1, [0.922, 0.922, 0.961, 0.157]), c(1, [0.235, 0.235, 0.263, 0.549]), c(1, [0.922, 0.922, 0.961, 0.4])),
        "quaternarySystemFillColor": V(c(4, [0.455, 0.455, 0.502, 0.08]), c(4, [0.463, 0.463, 0.502, 0.18]), c(4, [0.455, 0.455, 0.502, 0.16]), c(4, [0.463, 0.463, 0.502, 0.26])),
        "secondaryLabelColor": V(c(1, [0.235, 0.235, 0.263, 0.6]), c(1, [0.922, 0.922, 0.961, 0.6]), c(1, [0.235, 0.235, 0.263, 0.8]), c(1, [0.922, 0.922, 0.961, 0.698])),
        "secondarySystemBackgroundColor": V(c(4, [0.949, 0.949, 0.969, 1]), c(4, [0.11, 0.11, 0.118, 1]), c(4, [0.922, 0.922, 0.941, 1]), c(4, [0.141, 0.141, 0.149, 1])),
        "secondarySystemFillColor": V(c(4, [0.471, 0.471, 0.502, 0.16]), c(4, [0.471, 0.471, 0.502, 0.32]), c(4, [0.471, 0.471, 0.502, 0.24]), c(4, [0.471, 0.471, 0.502, 0.4])),
        "secondarySystemGroupedBackgroundColor": V(c(6, [1, 1]), c(4, [0.11, 0.11, 0.118, 1]), c(6, [1, 1]), c(4, [0.141, 0.141, 0.149, 1])),
        "separatorColor": V(c(4, [0.235, 0.235, 0.263, 0.12]), c(4, [0.329, 0.329, 0.345, 0.5]), c(4, [0.235, 0.235, 0.263, 0.12]), c(4, [0.329, 0.329, 0.345, 0.5])),
        "systemBackgroundColor": V(c(6, [1, 1]), c(6, [0, 1]), c(6, [1, 1]), c(6, [0, 1])),
        "systemBlueColor": V(c(1, [0, 0.533, 1, 1]), c(1, [0, 0.569, 1, 1]), c(1, [0.118, 0.431, 0.957, 1]), c(1, [0.361, 0.722, 1, 1])),
        "systemBrownColor": V(c(1, [0.675, 0.498, 0.369, 1]), c(1, [0.718, 0.541, 0.4, 1]), c(1, [0.584, 0.427, 0.318, 1]), c(1, [0.859, 0.651, 0.475, 1])),
        "systemCyanColor": V(c(1, [0, 0.753, 0.91, 1]), c(1, [0.235, 0.827, 0.996, 1]), c(1, [0, 0.494, 0.682, 1]), c(1, [0.427, 0.851, 1, 1])),
        "systemFillColor": V(c(4, [0.471, 0.471, 0.502, 0.2]), c(4, [0.471, 0.471, 0.502, 0.36]), c(4, [0.471, 0.471, 0.502, 0.28]), c(4, [0.471, 0.471, 0.502, 0.44])),
        "systemGray2Color": V(c(4, [0.682, 0.682, 0.698, 1]), c(4, [0.388, 0.388, 0.4, 1]), c(4, [0.557, 0.557, 0.576, 1]), c(4, [0.486, 0.486, 0.502, 1])),
        "systemGray3Color": V(c(4, [0.78, 0.78, 0.8, 1]), c(4, [0.282, 0.282, 0.29, 1]), c(4, [0.682, 0.682, 0.698, 1]), c(4, [0.329, 0.329, 0.337, 1])),
        "systemGray4Color": V(c(4, [0.82, 0.82, 0.839, 1]), c(4, [0.227, 0.227, 0.235, 1]), c(4, [0.737, 0.737, 0.753, 1]), c(4, [0.267, 0.267, 0.275, 1])),
        "systemGray5Color": V(c(4, [0.898, 0.898, 0.918, 1]), c(4, [0.173, 0.173, 0.18, 1]), c(4, [0.847, 0.847, 0.863, 1]), c(4, [0.212, 0.212, 0.22, 1])),
        "systemGray6Color": V(c(4, [0.949, 0.949, 0.969, 1]), c(4, [0.11, 0.11, 0.118, 1]), c(4, [0.922, 0.922, 0.941, 1]), c(4, [0.141, 0.141, 0.149, 1])),
        "systemGrayColor": V(c(1, [0.557, 0.557, 0.576, 1]), c(1, [0.557, 0.557, 0.576, 1]), c(1, [0.424, 0.424, 0.439, 1]), c(1, [0.682, 0.682, 0.698, 1])),
        "systemGreenColor": V(c(1, [0.204, 0.78, 0.349, 1]), c(1, [0.188, 0.82, 0.345, 1]), c(1, [0, 0.537, 0.196, 1]), c(1, [0.29, 0.851, 0.408, 1])),
        "systemGroupedBackgroundColor": V(c(4, [0.949, 0.949, 0.969, 1]), c(6, [0, 1]), c(4, [0.922, 0.922, 0.941, 1]), c(6, [0, 1])),
        "systemIndigoColor": V(c(1, [0.38, 0.333, 0.961, 1]), c(1, [0.42, 0.365, 1, 1]), c(1, [0.337, 0.29, 0.871, 1]), c(1, [0.655, 0.667, 1, 1])),
        "systemMintColor": V(c(1, [0, 0.784, 0.702, 1]), c(1, [0, 0.855, 0.765, 1]), c(1, [0, 0.522, 0.459, 1]), c(1, [0.329, 0.875, 0.796, 1])),
        "systemOrangeColor": V(c(1, [1, 0.553, 0.157, 1]), c(1, [1, 0.573, 0.188, 1]), c(1, [0.773, 0.325, 0, 1]), c(1, [1, 0.627, 0.337, 1])),
        "systemPinkColor": V(c(1, [1, 0.176, 0.333, 1]), c(1, [1, 0.216, 0.373, 1]), c(1, [0.906, 0.071, 0.302, 1]), c(1, [1, 0.541, 0.769, 1])),
        "systemPurpleColor": V(c(1, [0.796, 0.188, 0.878, 1]), c(1, [0.859, 0.204, 0.949, 1]), c(1, [0.69, 0.184, 0.761, 1]), c(1, [0.918, 0.553, 1, 1])),
        "systemRedColor": V(c(1, [1, 0.22, 0.235, 1]), c(1, [1, 0.259, 0.271, 1]), c(1, [0.914, 0.082, 0.176, 1]), c(1, [1, 0.38, 0.396, 1])),
        "systemTealColor": V(c(1, [0, 0.765, 0.816, 1]), c(1, [0, 0.824, 0.878, 1]), c(1, [0, 0.506, 0.596, 1]), c(1, [0.231, 0.867, 0.925, 1])),
        "systemYellowColor": V(c(1, [1, 0.8, 0, 1]), c(1, [1, 0.839, 0, 1]), c(1, [0.631, 0.416, 0, 1]), c(1, [0.996, 0.875, 0.263, 1])),
        "tertiaryLabelColor": V(c(1, [0.235, 0.235, 0.263, 0.298]), c(1, [0.922, 0.922, 0.961, 0.298]), c(1, [0.235, 0.235, 0.263, 0.698]), c(1, [0.922, 0.922, 0.961, 0.549])),
        "tertiarySystemBackgroundColor": V(c(6, [1, 1]), c(4, [0.173, 0.173, 0.18, 1]), c(6, [1, 1]), c(4, [0.212, 0.212, 0.22, 1])),
        "tertiarySystemFillColor": V(c(4, [0.463, 0.463, 0.502, 0.12]), c(4, [0.463, 0.463, 0.502, 0.24]), c(4, [0.463, 0.463, 0.502, 0.2]), c(4, [0.463, 0.463, 0.502, 0.32])),
        "tertiarySystemGroupedBackgroundColor": V(c(4, [0.949, 0.949, 0.969, 1]), c(4, [0.173, 0.173, 0.18, 1]), c(4, [0.922, 0.922, 0.941, 1]), c(4, [0.212, 0.212, 0.22, 1])),
        "tintColor": V(c(1, [0, 0.533, 1, 1]), c(1, [0, 0.569, 1, 1]), c(1, [0.118, 0.431, 0.957, 1]), c(1, [0.361, 0.722, 1, 1])),
    ]
}
