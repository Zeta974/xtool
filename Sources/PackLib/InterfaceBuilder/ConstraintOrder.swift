import Foundation

/// Where Xcode lists a constraint among those of its owner.
struct ConstraintOrder {
    private var place: [CGFloat]
    private var itemID: String
    private var details: [Double]
    private var id: String

    static func < (lhs: ConstraintOrder, rhs: ConstraintOrder) -> Bool {
        if lhs.place != rhs.place { return lhs.place.lexicographicallyPrecedes(rhs.place) }
        if lhs.itemID != rhs.itemID { return lhs.itemID < rhs.itemID }
        if lhs.details != rhs.details { return lhs.details.lexicographicallyPrecedes(rhs.details) }
        return lhs.id < rhs.id
    }

    /// Measured with storyboards that constrain every pair of items and attributes (the `N`, `O` and `G`
    /// probes in .github/ibtool-probe): first the item closest to the top left corner of the screen, then
    /// what the item is tied to, the attributes, and how long a line Interface Builder draws for it.
    init(_ constraint: Constraint, owner: InterfaceNode) {
        // The constraints of an item come together, those with the owner included.
        let ownerItem = LayoutItem.view(owner)
        var (item, other) = (constraint.first, constraint.second ?? ownerItem)
        if item == ownerItem, let second = constraint.second { (item, other) = (second, item) }
        let attribute = constraint.firstAttribute
        let secondAttribute = constraint.secondAttribute

        func depth(_ item: LayoutItem) -> Int { item.view.ancestors.count + (item.isView ? 0 : 1) }
        let (itemDepth, otherDepth) = (depth(item), depth(other))
        // Items deeper in the tree come first, then the owner, then the item's siblings.
        var relationship = [-Double(max(itemDepth, otherDepth))]
        let line: [CGFloat]
        if other == ownerItem {
            let center = min(attribute.centerRank, secondAttribute?.centerRank ?? 2)
            relationship += [1, Double(center)]
            line = Self.ownerLineOrder(constraint, isOwnerFirst: constraint.first == ownerItem)
        } else {
            let sameSize = attribute == secondAttribute && [.width, .height].contains(attribute)
            relationship += itemDepth == otherDepth ? [2, sameSize ? 1 : 0] : [0, 0]
            line = Self.lineOrder(constraint)
        }
        let relation = switch constraint.relation {
        case -1: 0.0
        case 1: 1.0
        default: 2.0
        }
        let origin = Self.frame(of: item).origin
        place = [(origin.x * origin.x + origin.y * origin.y).squareRoot(), origin.x]
        itemID = item.id
        details = relationship + [
            Double(attribute.rank), Double(secondAttribute?.rank ?? -1), Double(constraint.priority), relation,
        ] + line.map(Double.init)
        id = constraint.id
    }

    /// An item's frame on screen. Interface Builder hasn't laid out safe areas yet: they are empty, in the
    /// top left corner of their view.
    private static func frame(of item: LayoutItem) -> CGRect {
        var frame = CGRect.zero
        for (index, view) in item.view.ancestors.enumerated() {
            // Cells are laid out on their own.
            if index > 0, view.className == "UITableViewCell" { break }
            let rect = view.documentFrame
            frame.origin.x += rect.minX
            frame.origin.y += rect.minY
            if index == 0, item.isView { frame.size = rect.size }
            if index == 0, case .guide(let guide) = item, guide.kind == .bottom { frame.origin.y += rect.height }
        }
        return frame
    }

    /// The same for constraints between an item and the view that holds them, which are drawn differently:
    /// longer gaps first, but the shorter way to a center.
    private static func ownerLineOrder(_ constraint: Constraint, isOwnerFirst: Bool) -> [CGFloat] {
        guard let second = constraint.second, let secondAttribute = constraint.secondAttribute else { return [0, 0] }
        let attribute = constraint.firstAttribute
        let isSize = [.width, .height].contains(attribute)
        guard attribute != secondAttribute, !isSize else { return [0, 0] }
        let gap = abs(attribute.position(in: frame(of: constraint.first)) - secondAttribute.position(in: frame(of: second)))
        let isCentered = min(attribute.centerRank, secondAttribute.centerRank) < 2
        return isCentered ? [gap, 0] : [-gap, isOwnerFirst ? 1 : 0]
    }

    /// Longer lines first, then the ones further down or to the right.
    ///
    /// Items aligned with each other have a line along both of them; otherwise it spans the gap between
    /// the two attributes.
    private static func lineOrder(_ constraint: Constraint) -> [CGFloat] {
        guard let second = constraint.second, let secondAttribute = constraint.secondAttribute else { return [0, 0] }
        let attribute = constraint.firstAttribute
        let (from, to) = (frame(of: constraint.first), frame(of: second))
        let both = from.union(to)
        let along = attribute.isHorizontal ? [-both.height, -both.minY] : [-both.width, -both.minX]
        let isSize = [.width, .height].contains(attribute)
        let isCentered = min(attribute.centerRank, secondAttribute.centerRank) < 2
        if !isSize, attribute == secondAttribute || isCentered, constraint.constant == 0, !constraint.isSymbolic {
            return along
        }
        let start = attribute.position(in: from)
        let end = (isSize ? attribute : secondAttribute).position(in: to)
        if start == end { return along }
        return [-abs(start - end), isSize ? 0 : -min(start, end)]
    }
}
