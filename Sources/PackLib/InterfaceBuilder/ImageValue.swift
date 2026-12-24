import Foundation

/// `UIImageNibPlaceholder`: an image the app looks up by name at run time.
struct ImageValue: Hashable {
    var name: String
    /// An SF Symbol.
    var isSystem: Bool
    var renderingMode = 0
    var configuration = SymbolConfigurationValue()
}

/// `UIImageSymbolConfiguration`; zero means unspecified.
struct SymbolConfigurationValue: Hashable {
    var scale = 0
    var pointSize = 0.0
    var weight = 0
}

extension NibObjectFactory {
    func image(_ image: ImageValue) -> Value {
        shared("image \(image)") {
            // ibtool compiles the storyboard on its own, without the asset catalog: it writes 1x1.
            let side: Float = image.isSystem ? 0 : 1
            var values: [(key: String, value: Value)] = [
                ("UIImageWidth", .float(side)),
                ("UIImageHeight", .float(side)),
                ("UIResourceName", string(image.name)),
                ("UISystemSymbolResourceName", image.isSystem ? string(image.name) : .nil),
            ]
            if image.renderingMode != 0 { values.append(("UIRenderingMode", .integer(Int64(image.renderingMode)))) }
            let configuration = image.configuration
            values.append(("UISymbolImageConfiguration",
                           configuration == SymbolConfigurationValue() ? .nil : symbolConfiguration(configuration)))
            values.append(("UIResourceCatalogName", .nil))
            return Object("UIImageNibPlaceholder", values)
        }
    }

    func symbolConfiguration(_ configuration: SymbolConfigurationValue) -> Value {
        shared("symbol configuration \(configuration)") {
            var values: [(key: String, value: Value)] = []
            if configuration.scale != 0 { values.append(("UISymbolScale", .integer(Int64(configuration.scale)))) }
            if configuration.pointSize != 0 { values.append(("UIPointSize", .float(Float(configuration.pointSize)))) }
            if configuration.weight != 0 { values.append(("UISymbolWeight", .integer(Int64(configuration.weight)))) }
            return Object("UIImageSymbolConfiguration", values)
        }
    }
}
