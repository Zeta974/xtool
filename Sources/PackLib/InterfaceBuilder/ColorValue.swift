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

    static let label = system("labelColor")
    /// Labels are drawn in it while they are highlighted, unless they say otherwise.
    static let highlightedText = ColorValue(components: .white(0, alpha: 1), systemName: "blackColor")
    static let clear = ColorValue(components: .white(0, alpha: 0), systemName: "clearColor")

    /// One of UIKit's named colors.
    static func system(_ name: String) -> ColorValue { ColorValue(components: systemColors[name]!, systemName: name) }

    /// Reads a `<color>` element.
    init(_ element: CoreDataModel.Element, resources: Resources) throws {
        let attributes = element.attributes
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
        self = try Self.explicit(attributes)
    }

    /// A color given by its components.
    private static func explicit(_ attributes: [String: String]) throws -> ColorValue {
        func number(_ name: String) throws -> Double {
            guard let text = attributes[name], let value = Double(text) else {
                throw StoryboardError.invalid("color without \(name)")
            }
            return value
        }
        let alpha = try number("alpha")
        func white(_ value: Double) -> ColorValue {
            // Interface Builder recognizes UIColor.blackColor, .whiteColor and .clearColor.
            let name: String? = switch (value, alpha) {
            case (0, 1): "blackColor"
            case (1, 1): "whiteColor"
            case (0, 0): "clearColor"
            default: nil
            }
            return ColorValue(components: .white(value, alpha: alpha), systemName: name)
        }
        func rgb(from space: RGBSpace? = nil) throws -> ColorValue {
            var color = [try number("red"), try number("green"), try number("blue")]
            if let space { color = space.sRGB(color) }
            return ColorValue(components: .rgb(red: color[0], green: color[1], blue: color[2], alpha: alpha))
        }
        switch (attributes["colorSpace"], attributes["customColorSpace"]) {
        case ("custom", "sRGB"):
            return try rgb()
        case ("custom", "displayP3"):
            return try rgb(from: .displayP3)
        case ("custom", "genericGamma22GrayColorSpace"):
            return white(try number("white"))
        case ("calibratedRGB", _):
            return try rgb(from: .calibrated)
        case ("calibratedWhite", _):
            return white(RGBSpace.calibrated.sRGB(gray: try number("white")))
        case ("deviceRGB", _):
            return try rgb(from: .device)
        case ("deviceWhite", _):
            return white(RGBSpace.device.sRGB(gray: try number("white")))
        case let (space, custom):
            throw StoryboardError.unsupported("color space \(custom ?? space ?? "none")")
        }
    }

    /// The color as UIKit archives it: UIKit's system colors are exact fractions of 255, Xcode's
    /// own table rounds them to 10 digits.
    var uiKitValue: ColorValue {
        guard systemName != nil, case let .rgb(red, green, blue, alpha) = components else { return self }
        func exact(_ value: Double) -> Double {
            let fraction = (value * 255).rounded() / 255
            return abs(value - fraction) < 1e-9 ? fraction : value
        }
        var color = self
        color.components = .rgb(red: exact(red), green: exact(green), blue: exact(blue), alpha: exact(alpha))
        return color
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

    /// Pre-iOS 13 `cocoaTouchSystemColor` colors, as Xcode 26.6 archives them.
    static let classicSystemColors: [String: Components] = [
        "groupTableViewBackgroundColor": .rgb(red: 0.9490196078, green: 0.9490196078, blue: 0.968627451, alpha: 1),
        "darkTextColor": .white(0, alpha: 1),
    ]

    /// Xcode 26.6's values for `systemColor` names (light appearance), read from its nibs.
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
        "systemGrayColor": .rgb(red: 0.5568627451, green: 0.5568627451, blue: 0.5764705882, alpha: 1),
        "systemGray2Color": .rgb(red: 0.6823529412, green: 0.6823529412, blue: 0.6980392157, alpha: 1),
        "systemGray3Color": .rgb(red: 0.7803921569, green: 0.7803921569, blue: 0.8, alpha: 1),
        "systemGray4Color": .rgb(red: 0.8196078431, green: 0.8196078431, blue: 0.8392156863, alpha: 1),
        "systemGray5Color": .rgb(red: 0.8980392157, green: 0.8980392157, blue: 0.9176470588, alpha: 1),
        "systemGray6Color": .rgb(red: 0.9490196078, green: 0.9490196078, blue: 0.968627451, alpha: 1),
        "labelColor": .white(0, alpha: 1),
        "secondaryLabelColor": .rgb(red: 0.2352941176, green: 0.2352941176, blue: 0.262745098, alpha: 0.6),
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

/// A color space Xcode converts to sRGB when it compiles a storyboard.
///
/// The curves and matrices were measured with the `X` probes in .github/ibtool-probe. ColorSync calculates
/// in single precision with approximated powers, so the last bits of a component may differ from Xcode's
/// (by less than 0.0000003).
private struct RGBSpace {
    let linear: @Sendable (Double) -> Double
    /// Linear components to linear sRGB, by row.
    let matrix: [[Double]]

    private static let identity: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]

    static let device = RGBSpace(linear: sRGBToLinear, matrix: identity)
    static let displayP3 = RGBSpace(linear: sRGBToLinear, matrix: [
        [1.225002793, -0.2249755494, -0.00002723933515],
        [-0.04209221853, 1.042070801, 0.00002146698853],
        [-0.01962492478, -0.07860995404, 1.098234957],
    ])
    /// Interface Builder's old "calibrated" colors: gamma 1.8, straight near black.
    static let calibrated = RGBSpace(linear: { $0 <= 1 / 32 ? $0 / 16 : pow($0, 1.8) }, matrix: [
        [1.025241915, -0.026545259, 0.001303505],
        [0.019400785, 0.948009013, 0.032590357],
        [-0.001762135, -0.00143448, 1.003196769],
    ])

    func sRGB(_ color: [Double]) -> [Double] {
        let linear = color.map(linear)
        return matrix.map { row in Self.encoded(zip(row, linear).map { $0 * $1 }.reduce(0, +)) }
    }

    func sRGB(gray: Double) -> Double { Self.encoded(linear(gray)) }

    @Sendable private static func sRGBToLinear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> Double {
        let magnitude = abs(value)
        let result = magnitude <= 0.0031308 ? magnitude * 12.92 : 1.055 * pow(magnitude, 1 / 2.4) - 0.055
        return Double(Float(value < 0 ? -result : result))
    }
}
