import Foundation

/// `NSLayoutConstraint.Attribute`.
enum LayoutAttribute: Int {
    case left = 1, right, top, bottom, leading, trailing, width, height, centerX, centerY, lastBaseline, firstBaseline
    case leftMargin, rightMargin, topMargin, bottomMargin, leadingMargin, trailingMargin
    case centerXWithinMargins, centerYWithinMargins

    private static let names: [String: LayoutAttribute] = [
        "left": .left, "right": .right, "top": .top, "bottom": .bottom, "leading": .leading, "trailing": .trailing,
        "width": .width, "height": .height, "centerX": .centerX, "centerY": .centerY, "baseline": .lastBaseline,
        "lastBaseline": .lastBaseline, "firstBaseline": .firstBaseline, "leftMargin": .leftMargin,
        "rightMargin": .rightMargin, "topMargin": .topMargin, "bottomMargin": .bottomMargin,
        "leadingMargin": .leadingMargin, "trailingMargin": .trailingMargin,
        "centerXWithinMargins": .centerXWithinMargins, "centerYWithinMargins": .centerYWithinMargins,
    ]

    /// The order Xcode lists an item's constraints in.
    private static let order: [LayoutAttribute] = [
        .centerXWithinMargins, .centerX, .rightMargin, .leftMargin, .right, .left, .trailingMargin, .leadingMargin,
        .trailing, .leading, .width, .centerYWithinMargins, .centerY, .topMargin, .bottomMargin, .bottom, .top,
        .firstBaseline, .lastBaseline, .height,
    ]

    init?(name: String) {
        guard let attribute = Self.names[name] else { return nil }
        self = attribute
    }

    var rank: Int { Self.order.firstIndex(of: self)! }

    /// Constraints with the owner list the centered ones first.
    var centerRank: Int {
        switch self {
        case .centerX, .centerXWithinMargins: 0
        case .centerY, .centerYWithinMargins: 1
        default: 2
        }
    }

    var isHorizontal: Bool {
        switch withoutMargin {
        case .left, .right, .leading, .trailing, .width, .centerX: true
        default: false
        }
    }

    /// Where a line for the attribute starts; for sizes, that is the view's origin.
    func position(in frame: CGRect) -> CGFloat {
        switch withoutMargin {
        case .left, .leading, .width: frame.minX
        case .right, .trailing: frame.maxX
        case .centerX: frame.midX
        case .bottom, .lastBaseline: frame.maxY
        case .centerY: frame.midY
        default: frame.minY
        }
    }

    /// The attribute as iOS 7, which had no margins, knows it.
    var withoutMargin: LayoutAttribute {
        switch self {
        case .leftMargin: .left
        case .rightMargin: .right
        case .topMargin: .top
        case .bottomMargin: .bottom
        case .leadingMargin: .leading
        case .trailingMargin: .trailing
        case .centerXWithinMargins: .centerX
        case .centerYWithinMargins: .centerY
        default: self
        }
    }

    /// How far the margin lies from `withoutMargin`.
    var marginOffset: Double {
        switch self {
        case .leftMargin, .topMargin, .leadingMargin: 8
        case .rightMargin, .bottomMargin, .trailingMargin: -8
        default: 0
        }
    }
}
