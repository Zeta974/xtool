extension AssetSymbolGenerator {
    /// A framework type that gets `Color.brand` style names.
    struct Host {
        var framework: Framework
        /// What is extended, e.g. `SwiftUI.ShapeStyle where Self == SwiftUI.Color`.
        var extended: String
        /// The type of the names.
        var type: String
        /// Where the names work, if the framework's module is found where it can't be used.
        var condition: String?
        var hasNamespaces = true
        var warnsAboutConflicts = true
        /// Names the type already has, which actool leaves out.
        var conflicts: Set<String>

        var shortName: String { String(type.drop { $0 != "." }.dropFirst()) }

        static let shapeStyle = Host(
            framework: .swiftUI,
            extended: "SwiftUI.ShapeStyle where Self == SwiftUI.Color",
            type: "SwiftUI.Color",
            hasNamespaces: false,
            warnsAboutConflicts: false,
            conflicts: swiftUIColors
        )
    }

    static let macCondition = "!targetEnvironment(macCatalyst)"
    static let mobileCondition = "!os(watchOS)"

    var colorHosts: [Host] {
        [
            Host(framework: .appKit, extended: "AppKit.NSColor", type: "AppKit.NSColor",
                 condition: Self.macCondition, conflicts: Self.appKitColors),
            Host(framework: .uiKit, extended: "UIKit.UIColor", type: "UIKit.UIColor",
                 condition: Self.mobileCondition, conflicts: Self.uiKitColors),
            Host(framework: .swiftUI, extended: "SwiftUI.Color", type: "SwiftUI.Color", conflicts: Self.swiftUIColors),
        ]
    }

    var imageHosts: [Host] {
        [
            Host(framework: .appKit, extended: "AppKit.NSImage", type: "AppKit.NSImage",
                 condition: Self.macCondition, conflicts: ["imageTypes", "imageUnfilteredTypes"]),
            Host(framework: .uiKit, extended: "UIKit.UIImage", type: "UIKit.UIImage",
                 condition: Self.mobileCondition, conflicts: ["actions", "add", "checkmark", "remove", "strokedCheckmark"]),
        ]
    }

    // Found by asking actool about every name in the frameworks' interfaces.

    private static let systemColors: Set<String> = [
        "black", "blue", "brown", "clear", "cyan", "darkGray", "gray", "green", "lightGray", "magenta", "orange",
        "purple", "red", "systemBlue", "systemBrown", "systemCyan", "systemGray", "systemGreen", "systemIndigo",
        "systemMint", "systemOrange", "systemPink", "systemPurple", "systemRed", "systemTeal", "systemYellow",
        "white", "yellow",
    ]

    private static let appKitColors = systemColors.union([
        "alternatingContentBackgroundColors", "controlAlternatingRowBackgroundColors", "currentControlTint",
        "ignoresAlpha", "scrubberTexturedBackground",
    ])

    private static let uiKitColors = systemColors.union([
        "buttonFontSize", "darkText", "groupTableViewBackground", "label", "labelFontSize", "lightText", "link",
        "opaqueSeparator", "placeholderText", "quaternaryLabel", "quaternarySystemFill", "secondaryLabel",
        "secondarySystemBackground", "secondarySystemFill", "secondarySystemGroupedBackground", "separator",
        "smallSystemFontSize", "systemBackground", "systemFill", "systemFontSize", "systemGray2", "systemGray3",
        "systemGray4", "systemGray5", "systemGray6", "systemGroupedBackground", "tertiaryLabel",
        "tertiarySystemBackground", "tertiarySystemFill", "tertiarySystemGroupedBackground",
    ])

    private static let swiftUIColors: Set<String> = [
        "black", "blue", "brown", "clear", "cyan", "gray", "green", "indigo", "mint", "orange", "pink", "primary",
        "purple", "red", "secondary", "teal", "white", "yellow",
    ]
}
