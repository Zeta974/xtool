import Foundation

/// Puts small images next to each other in one larger image, the way actool (Xcode 26.6)
/// does: Jake Gordon's binary tree packer, with an atlas that grows as needed.
///
/// Every image takes one more pixel on each side, which repeats its edge.
enum AtlasPacker {
    struct Size: Equatable, Sendable {
        var width: Int
        var height: Int
    }

    struct Point: Equatable, Sendable {
        var x: Int
        var y: Int
    }

    struct Placement: Equatable, Sendable {
        /// The atlas's size.
        var size: Size
        /// Where each image starts, from the atlas's bottom left corner.
        var origins: [Point]
    }

    /// Places images of these sizes, the largest one first.
    static func place(_ sizes: [Size]) -> Placement {
        var tree = Tree(root: Size(width: (sizes.first?.width ?? 0) + 2, height: (sizes.first?.height ?? 0) + 2))
        let origins = sizes.map { size in
            let node = tree.add(Size(width: size.width + 2, height: size.height + 2))
            return Point(x: node.x + 2, y: node.y + 2)
        }
        let root = tree.nodes[tree.root]
        return Placement(size: Size(width: (root.width + 2) & ~1, height: (root.height + 2) & ~1), origins: origins)
    }

    private struct Tree {
        struct Node {
            var x: Int, y: Int, width: Int, height: Int
            /// The free areas to the right of and above the image in this node, once it has one.
            var children: (right: Int, above: Int)?
        }

        var nodes: [Node]
        var root = 0

        init(root size: Size) {
            nodes = [Node(x: 0, y: 0, width: size.width, height: size.height)]
        }

        mutating func add(_ size: Size) -> Point {
            if let node = find(size) { return split(node, size) }
            let current = nodes[root]
            let canGrowAbove = size.width <= current.width
            let canGrowRight = size.height <= current.height
            // Grow in the direction that keeps the atlas square.
            if canGrowRight, current.height >= current.width + size.width { return growRight(size) }
            if canGrowAbove, current.width >= current.height + size.height { return growAbove(size) }
            if canGrowRight { return growRight(size) }
            // An image that is wider and taller than the atlas can't come here with images
            // sorted by area only if it's very long: make room for it first.
            if !canGrowAbove { widen(to: size.width) }
            return growAbove(size)
        }

        private func find(_ size: Size) -> Int? {
            var stack = [root]
            while let index = stack.popLast() {
                let node = nodes[index]
                if let children = node.children {
                    stack.append(children.above)
                    stack.append(children.right)
                } else if size.width <= node.width, size.height <= node.height {
                    return index
                }
            }
            return nil
        }

        private mutating func split(_ index: Int, _ size: Size) -> Point {
            let node = nodes[index]
            nodes.append(Node(
                x: node.x + size.width, y: node.y, width: node.width - size.width, height: size.height
            ))
            nodes.append(Node(
                x: node.x, y: node.y + size.height, width: node.width, height: node.height - size.height
            ))
            nodes[index].children = (nodes.count - 2, nodes.count - 1)
            return Point(x: node.x, y: node.y)
        }

        private mutating func growRight(_ size: Size) -> Point {
            let old = nodes[root]
            nodes.append(Node(x: old.width, y: 0, width: size.width, height: old.height))
            nodes.append(Node(
                x: 0, y: 0, width: old.width + size.width, height: old.height, children: (nodes.count - 1, root)
            ))
            root = nodes.count - 1
            return split(find(size)!, size)
        }

        private mutating func growAbove(_ size: Size) -> Point {
            let old = nodes[root]
            nodes.append(Node(x: 0, y: old.height, width: old.width, height: size.height))
            nodes.append(Node(
                x: 0, y: 0, width: old.width, height: old.height + size.height, children: (root, nodes.count - 1)
            ))
            root = nodes.count - 1
            return split(find(size)!, size)
        }

        private mutating func widen(to width: Int) {
            let old = nodes[root]
            nodes.append(Node(x: old.width, y: 0, width: width - old.width, height: old.height))
            nodes.append(Node(x: 0, y: 0, width: width, height: old.height, children: (nodes.count - 1, root)))
            root = nodes.count - 1
        }
    }
}
