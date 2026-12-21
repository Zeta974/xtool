/// How a folder in a catalog is treated, going by its extension.
public enum AssetFolderKind: Sendable, Hashable {
    case imageSet
    case colorSet
    case dataSet
    case appIconSet
    /// An asset type actool compiles for iOS that AssetKit doesn't yet (like "symbolset").
    case unsupported
    /// An asset type for another platform, which actool doesn't compile into an iOS app.
    case otherPlatform
    /// A plain folder. actool treats folders with extensions it doesn't know
    /// (like "Icons.v2") the same way.
    case group

    public init(extension ext: String) {
        switch ext {
        case "imageset": self = .imageSet
        case "colorset": self = .colorSet
        case "dataset": self = .dataSet
        case "appiconset": self = .appIconSet
        case "symbolset", "spriteatlas", "textureset", "cubetextureset", "mipmapset", "arresourcegroup",
             "launchimage", "stickerpack":
            self = .unsupported
        // tvOS image stacks and brand assets, visionOS icons, watchOS complications.
        case "imagestack", "brandassets", "solidimagestack", "complicationset": self = .otherPlatform
        default: self = .group
        }
    }
}
