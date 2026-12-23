/// Which app icon sets of a catalog to compile, and how, like actool's app icon options.
public struct AppIconSelection: Sendable, Hashable {
    /// actool's `--standalone-icon-behavior`: which icons are also written as PNGs next to
    /// `Assets.car`, and listed in Info.plist's `CFBundleIconFiles`.
    public enum StandaloneIcons: String, Sendable {
        case `default`
        case none
        /// The default ones and the 1024x1024 icon.
        case all
    }

    /// The app's icon (`--app-icon`). Without a name, the catalog's only app icon set.
    public var primary: String?
    /// Icons the app can switch to with `setAlternateIconName` (`--alternate-app-icon`).
    /// Like actool, names without an app icon set are ignored.
    public var alternates: [String]
    /// Whether every other app icon set is an alternate icon (`--include-all-app-icons`).
    public var includesAll: Bool
    public var standaloneIcons: StandaloneIcons

    public init(
        primary: String? = nil,
        alternates: [String] = [],
        includesAll: Bool = false,
        standaloneIcons: StandaloneIcons = .default
    ) {
        self.primary = primary
        self.alternates = alternates
        self.includesAll = includesAll
        self.standaloneIcons = standaloneIcons
    }

    /// Whether the app icon set called `name`, which isn't the primary one, is compiled too.
    public func isAlternate(_ name: String) -> Bool {
        name != primary && (includesAll || alternates.contains(name))
    }
}
