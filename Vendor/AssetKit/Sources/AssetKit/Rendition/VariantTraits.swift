/// What sets the variants of an image or a color apart besides appearance, scale and idiom, as
/// the values CoreUI looks renditions up by. 0 stands for any.
///
/// The numbers come from catalogs compiled by actool (Xcode 26.6).
struct VariantTraits: Sendable, Hashable {
    /// A language, like "fr" or "zh-Hans".
    var locale: String?
    var layoutDirection: UInt16 = 0
    var widthClass: UInt16 = 0
    var heightClass: UInt16 = 0
    var memory: UInt16 = 0
    var graphicsFeatureSet: UInt16 = 0
    var subtype: UInt16 = 0
    /// Xcode's "Left to Right, Mirrors": iOS flips the image for the other direction, which the
    /// set has no image of its own for.
    var isMirrored = false

    static let layoutDirections: [String: UInt16] = ["right-to-left": 4, "left-to-right": 5]
    private static let sizeClasses: [String: UInt16] = ["compact": 1, "regular": 2]
    private static let memoryClasses: [String: UInt16] = [
        "1GB": 1, "2GB": 2, "3GB": 4, "4GB": 3, "6GB": 6, "8GB": 8, "12GB": 12, "16GB": 16,
    ]
    private static let graphicsFeatureSets: [String: UInt16] = [
        "metal1v2": 1, "metal2v2": 2, "metal3v1": 3, "metal4v1": 5, "metal5v1": 6,
        "apple1": 1, "apple2": 2, "apple3": 4, "apple4": 5, "apple5": 6,
        "apple6": 7, "apple7": 8, "apple8": 9, "apple9": 10, "apple10": 11,
    ]
    private static let subtypes: [String: UInt16] = [
        "retina4": 568, "667h": 569, "736h": 570, "1792h": 1792, "2436h": 2436, "2688h": 2688,
    ]

    init(locale: String? = nil, subtype: UInt16 = 0) {
        self.locale = locale
        self.subtype = subtype
    }

    /// The traits of an image set's entry, and the settings of it whose number isn't known.
    static func parse(_ image: ImageSetContents.Image) -> (traits: VariantTraits, unknown: [String]) {
        var unknown: [String] = []
        func number(_ value: String?, in table: [String: UInt16]) -> UInt16 {
            guard let value else { return 0 }
            if let number = table[value] { return number }
            unknown.append(value)
            return 0
        }
        var traits = VariantTraits(locale: image.locale)
        traits.layoutDirection = number(image.languageDirection, in: layoutDirections)
        traits.widthClass = number(image.widthClass, in: sizeClasses)
        traits.heightClass = number(image.heightClass, in: sizeClasses)
        traits.memory = number(image.memory, in: memoryClasses)
        traits.graphicsFeatureSet = number(image.graphicsFeatureSet, in: graphicsFeatureSets)
        traits.subtype = number(image.subtype, in: subtypes)
        return (traits, unknown)
    }
}
