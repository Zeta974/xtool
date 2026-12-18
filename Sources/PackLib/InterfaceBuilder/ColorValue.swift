import Foundation

/// A storyboard `<color>` as Xcode's local nib encoder archives it (a `UIColor`).
struct ColorValue: Hashable, CustomStringConvertible {
    enum Components: Hashable {
        /// Extended sRGB.
        case rgb(red: Double, green: Double, blue: Double, alpha: Double)
        /// Generic gamma 2.2 gray.
        case white(Double, alpha: Double)
    }

    var components: Components
    /// `UISystemColorName`.
    var systemName: String?
    /// `UIDynamicCatalogName`: a color set of the app's asset catalog.
    var catalogName: String?

    var description: String {
        "\(components) \(systemName ?? "-") \(catalogName ?? "-")"
    }

    init(components: Components, systemName: String? = nil, catalogName: String? = nil) {
        self.components = components
        self.systemName = systemName
        self.catalogName = catalogName
    }

    /// Reads a `<color>` element.
    init(_ element: CoreDataModel.Element, resources: Resources) throws {
        let attributes = element.attributes
        func number(_ name: String) throws -> Double {
            guard let text = attributes[name], let value = Double(text) else {
                throw StoryboardError.invalid("color without \(name)")
            }
            return value
        }
        if let name = attributes["systemColor"] ?? attributes["xcode11CocoaTouchSystemColor"] {
            guard let components = Self.systemColors[name] else {
                throw StoryboardError.unsupported("system color \(name)")
            }
            self.init(components: components, systemName: name)
            return
        }
        if let name = attributes["name"] {
            guard let definition = resources.namedColors[name] else {
                throw StoryboardError.invalid("named color \(name) has no definition in the storyboard")
            }
            var color = try ColorValue(definition, resources: Resources(nil))
            color.catalogName = name
            color.systemName = nil
            self = color
            return
        }
        if let name = attributes["cocoaTouchSystemColor"] {
            guard let components = Self.classicSystemColors[name] else {
                throw StoryboardError.unsupported("color \(name)")
            }
            self.init(components: components, systemName: name)
            return
        }
        guard attributes["colorSpace"] == "custom" else {
            throw StoryboardError.unsupported("color space \(attributes["colorSpace"] ?? "none")")
        }
        let alpha = try number("alpha")
        switch attributes["customColorSpace"] {
        case "sRGB":
            self.init(components: .rgb(red: try number("red"), green: try number("green"), blue: try number("blue"),
                                       alpha: alpha))
        case "displayP3":
            let (red, green, blue) = Self.sRGB(fromDisplayP3: try number("red"), try number("green"), try number("blue"))
            self.init(components: .rgb(red: red, green: green, blue: blue, alpha: alpha))
        case "genericGamma22GrayColorSpace":
            let white = try number("white")
            // Interface Builder recognizes UIColor.blackColor and .whiteColor.
            let name: String? = alpha == 1 && white == 0 ? "blackColor" : alpha == 1 && white == 1 ? "whiteColor" : nil
            self.init(components: .white(white, alpha: alpha), systemName: name)
        default:
            throw StoryboardError.unsupported("color space \(attributes["customColorSpace"] ?? "none")")
        }
    }

    /// The `UIColor` keys, in Xcode's order.
    func nibValues(string: (String) -> NibArchive.Value) -> [(key: String, value: NibArchive.Value)] {
        var values: [(key: String, value: NibArchive.Value)] = []
        if let systemName { values.append(("UISystemColorName", string(systemName))) }
        if let catalogName {
            values.append(("UIDynamicCatalogName", string(catalogName)))
            values.append(("UIDynamicCatalogUseNibBundle", .bool(true)))
        }
        func component(_ key: String, _ value: Double) {
            let float = Float(value)
            values.append((key, .float(float)))
            if Double(float) != value { values.append(("\(key)-Double", .double(value))) }
        }
        switch components {
        case let .rgb(red, green, blue, alpha):
            values.append(("UIColorComponentCount", .integer(4)))
            component("UIRed", red)
            component("UIGreen", green)
            component("UIBlue", blue)
            component("UIAlpha", alpha)
            let text = ([red, green, blue] + (alpha == 1 ? [] : [alpha])).map(Self.short).joined(separator: " ")
            values.append(("NSRGB", .data(Data(text.utf8))))
            values.append(("NSColorSpace", .integer(2)))
        case let .white(white, alpha):
            values.append(("UIColorComponentCount", .integer(2)))
            component("UIWhite", white)
            component("UIAlpha", alpha)
            let text = ([white] + (alpha == 1 ? [] : [alpha])).map(Self.short).joined(separator: " ")
            values.append(("NSWhite", .data(Data(text.utf8))))
            values.append(("NSColorSpace", .integer(4)))
        }
        return values
    }

    /// `%.3g`, as AppKit writes `NSRGB` and `NSWhite`.
    private static func short(_ value: Double) -> String {
        String(format: "%.3g", value)
    }

    /// Display P3 to extended sRGB (as ColorSync converts it).
    static func sRGB(fromDisplayP3 red: Double, _ green: Double, _ blue: Double) -> (Double, Double, Double) {
        func linear(_ value: Double) -> Double {
            let magnitude = abs(value)
            let result = magnitude <= 0.04045 ? magnitude / 12.92 : pow((magnitude + 0.055) / 1.055, 2.4)
            return value < 0 ? -result : result
        }
        func encoded(_ value: Double) -> Double {
            let magnitude = abs(value)
            let result = magnitude <= 0.0031308 ? magnitude * 12.92 : 1.055 * pow(magnitude, 1 / 2.4) - 0.055
            return value < 0 ? -result : result
        }
        let (r, g, b) = (linear(red), linear(green), linear(blue))
        let outR = 1.2249401762805598 * r - 0.22494017628055996 * g
        let outG = -0.04205695470968816 * r + 1.0420569547096881 * g
        let outB = -0.01963755459033443 * r - 0.07863604555063188 * g + 1.0982736001409663 * b
        return (encoded(outR), encoded(outG), encoded(outB))
    }

    /// Xcode 26.6's values for `systemColor` names (light appearance), read from its nibs.
    /// Pre-iOS 13 `cocoaTouchSystemColor` colors, as Xcode 26.6 archives them.
    static let classicSystemColors: [String: Components] = [
        "groupTableViewBackgroundColor": .rgb(red: 0.9490196078, green: 0.9490196078, blue: 0.968627451, alpha: 1),
    ]

    static let systemColors: [String: Components] = [
        "systemRedColor": .rgb(red: 1, green: 0.2196078431, blue: 0.2352941176, alpha: 1),
        "systemGreenColor": .rgb(red: 0.2039215686, green: 0.7803921569, blue: 0.3490196078, alpha: 1),
        "systemBlueColor": .rgb(red: 0, green: 0.5333333333, blue: 1, alpha: 1),
        "systemOrangeColor": .rgb(red: 1, green: 0.5529411765, blue: 0.1568627451, alpha: 1),
        "systemYellowColor": .rgb(red: 1, green: 0.8, blue: 0, alpha: 1),
        "systemPinkColor": .rgb(red: 1, green: 0.1764705882, blue: 0.3333333333, alpha: 1),
        "systemPurpleColor": .rgb(red: 0.7960784314, green: 0.1882352941, blue: 0.8784313725, alpha: 1),
        "systemTealColor": .rgb(red: 0, green: 0.7647058824, blue: 0.8156862745, alpha: 1),
        "systemIndigoColor": .rgb(red: 0.3803921569, green: 0.3333333333, blue: 0.9607843137, alpha: 1),
        "systemBrownColor": .rgb(red: 0.6745098039, green: 0.4980392157, blue: 0.368627451, alpha: 1),
        "systemMintColor": .rgb(red: 0, green: 0.7843137255, blue: 0.7019607843, alpha: 1),
        "systemCyanColor": .rgb(red: 0, green: 0.7529411765, blue: 0.9098039216, alpha: 1),
        "systemGray2Color": .rgb(red: 0.6823529412, green: 0.6823529412, blue: 0.6980392157, alpha: 1),
        "systemGray4Color": .rgb(red: 0.8196078431, green: 0.8196078431, blue: 0.8392156863, alpha: 1),
        "systemGray5Color": .rgb(red: 0.8980392157, green: 0.8980392157, blue: 0.9176470588, alpha: 1),
        "systemGray6Color": .rgb(red: 0.9490196078, green: 0.9490196078, blue: 0.968627451, alpha: 1),
        "labelColor": .white(0, alpha: 1),
        "tertiaryLabelColor": .rgb(red: 0.2352941176, green: 0.2352941176, blue: 0.262745098, alpha: 0.2980392157),
        "quaternaryLabelColor": .rgb(red: 0.2352941176, green: 0.2352941176, blue: 0.262745098, alpha: 0.1764705882),
        "systemFillColor": .rgb(red: 0.4705882353, green: 0.4705882353, blue: 0.5019607843, alpha: 0.2),
        "secondarySystemFillColor": .rgb(red: 0.4705882353, green: 0.4705882353, blue: 0.5019607843, alpha: 0.16),
        "tertiarySystemFillColor": .rgb(red: 0.462745098, green: 0.462745098, blue: 0.5019607843, alpha: 0.12),
        "quaternarySystemFillColor": .rgb(red: 0.4549019608, green: 0.4549019608, blue: 0.5019607843, alpha: 0.08),
        "placeholderTextColor": .rgb(red: 0.2352941176, green: 0.2352941176, blue: 0.262745098, alpha: 0.2980392157),
        "systemBackgroundColor": .white(1, alpha: 1),
        "secondarySystemBackgroundColor": .rgb(red: 0.9490196078, green: 0.9490196078, blue: 0.968627451, alpha: 1),
        "tertiarySystemBackgroundColor": .white(1, alpha: 1),
        "systemGroupedBackgroundColor": .rgb(red: 0.9490196078, green: 0.9490196078, blue: 0.968627451, alpha: 1),
        "secondarySystemGroupedBackgroundColor": .white(1, alpha: 1),
        "tertiarySystemGroupedBackgroundColor": .rgb(red: 0.9490196078, green: 0.9490196078, blue: 0.968627451,
                                                     alpha: 1),
        "separatorColor": .rgb(red: 0.2352941176, green: 0.2352941176, blue: 0.262745098, alpha: 0.12),
        "opaqueSeparatorColor": .rgb(red: 0.7764705882, green: 0.7764705882, blue: 0.7843137255, alpha: 1),
        "linkColor": .rgb(red: 0, green: 0.4784313725, blue: 1, alpha: 1),
        "darkTextColor": .white(0, alpha: 1),
        "lightTextColor": .white(1, alpha: 0.6),
        "tintColor": .rgb(red: 0, green: 0.5333333333, blue: 1, alpha: 1),
    ]
}
