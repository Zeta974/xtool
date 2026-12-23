import Foundation

/// Builds nib objects the way Xcode's encoders do: equal strings, numbers, colors, fonts and
/// images are shared.
final class NibObjectFactory {
    typealias Object = NibArchive.Object
    typealias Value = NibArchive.Value

    /// Whether UIKit archives the nib in a simulator, rather than Xcode's local nib encoder.
    let usesUIKit: Bool
    private var sharedObjects: [String: Object] = [:]

    init(usesUIKit: Bool = false) {
        self.usesUIKit = usesUIKit
    }

    func shared(_ key: String, _ make: () -> Object) -> Value {
        if let existing = sharedObjects[key] { return .object(existing) }
        let object = make()
        sharedObjects[key] = object
        return .object(object)
    }

    func string(_ value: String) -> Value {
        shared("string \(value)") { Object("NSString", [("NS.bytes", .data(Data(value.utf8)))]) }
    }

    func number(_ value: Double) -> Value {
        shared("double \(value)") { Object("NSNumber", [("NS.dblval", .double(value))]) }
    }

    func number(integer value: Int64) -> Value {
        shared("integer \(value)") { Object("NSNumber", [("NS.intval", .integer(value))]) }
    }

    /// `entries`: keys and values, alternating.
    func dictionary(_ entries: [Value], mutable: Bool = false) -> Value {
        // There is only one empty dictionary in UIKit's process, and one empty array.
        if usesUIKit, entries.isEmpty, !mutable {
            return shared("empty dictionary") { Object("NSDictionary", [("NSInlinedValue", .bool(true))]) }
        }
        return .object(Object(
            mutable ? "NSMutableDictionary" : "NSDictionary",
            [("NSInlinedValue", .bool(true))] + entries.map { ("UINibEncoderEmptyKey", $0) }
        ))
    }

    func array(_ items: [Value], mutable: Bool = false) -> Value {
        if usesUIKit, items.isEmpty, !mutable {
            return shared("empty array") { Object("NSArray", [("NSInlinedValue", .bool(true))]) }
        }
        return .object(Object(
            mutable ? "NSMutableArray" : "NSArray",
            [("NSInlinedValue", .bool(true))] + items.map { ("UINibEncoderEmptyKey", $0) }
        ))
    }

    func proxy(_ identifier: String) -> Value {
        .object(Object("UIProxyObject", [("UIProxiedObjectIdentifier", string(identifier))]))
    }

    func outlet(_ label: String, from source: Value, to destination: Value) -> Value {
        .object(Object("UIRuntimeOutletConnection", [
            ("UILabel", string(label)), ("UISource", source), ("UIDestination", destination),
        ]))
    }

    func color(_ color: ColorValue) -> Value {
        shared("color \(color)") {
            Object("UIColor", (usesUIKit ? color.uiKitValue : color).nibValues(string: string))
        }
    }

    /// `CGRect`, `CGPoint` and `CGSize` values: a 7 (double) tag byte, then the fields.
    static func geometry(_ values: Double...) -> Value { geometry(values) }

    static func geometry(_ values: [Double]) -> Value {
        var data = Data([7])
        for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return .data(data)
    }
}
