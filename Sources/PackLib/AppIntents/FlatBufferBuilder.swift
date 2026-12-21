import Foundation

/// A small FlatBuffers writer that lays objects out like Google's builders: back to front,
/// table fields in the order they are given, and equal vtables shared.
struct FlatBufferBuilder {
    /// Distance of an object's start from the end of the buffer.
    typealias Offset = Int

    enum Field {
        case uint8(UInt8)
        case uint16(UInt16)
        case uint64(UInt64)
        case offset(Offset)
        /// Left at its default, so not stored.
        case absent
    }

    /// The buffer from its last byte to its first.
    private var reversed: [UInt8] = []
    private var vtables: [(bytes: [UInt8], offset: Offset)] = []
    private var maxAlignment = 1

    /// Pads so that the buffer is aligned once `count` more bytes are written.
    private mutating func align(_ alignment: Int, after count: Int = 0) {
        maxAlignment = max(maxAlignment, alignment)
        let misaligned = (reversed.count + count) % alignment
        if misaligned != 0 { reversed.append(contentsOf: repeatElement(0, count: alignment - misaligned)) }
    }

    private static func bytes(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: value.littleEndian, Array.init)
    }

    private mutating func push(_ value: some FixedWidthInteger) {
        align(value.bitWidth / 8)
        reversed.append(contentsOf: Self.bytes(value).reversed())
    }

    private mutating func push(reference offset: Offset) {
        align(4)
        push(UInt32(reversed.count - offset + 4))
    }

    mutating func string(_ string: String) -> Offset {
        let utf8 = Array(string.utf8)
        align(4, after: utf8.count + 1)
        reversed.append(0)
        reversed.append(contentsOf: utf8.reversed())
        push(UInt32(utf8.count))
        return reversed.count
    }

    mutating func vector(_ offsets: [Offset]) -> Offset {
        align(4, after: 4 * offsets.count)
        for offset in offsets.reversed() { push(reference: offset) }
        push(UInt32(offsets.count))
        return reversed.count
    }

    mutating func table(_ fields: [Field]) -> Offset {
        let start = reversed.count
        var positions: [Offset?] = []
        for field in fields {
            switch field {
            case .uint8(let value): push(value)
            case .uint16(let value): push(value)
            case .uint64(let value): push(value)
            case .offset(let offset): push(reference: offset)
            case .absent:
                positions.append(nil)
                continue
            }
            positions.append(reversed.count)
        }
        push(Int32(0)) // set below, once the vtable's place is known
        let table = reversed.count

        let vtable = ([4 + 2 * fields.count, table - start] + positions.map { $0.map { table - $0 } ?? 0 })
            .flatMap { Self.bytes(UInt16($0)) }
        let vtableOffset: Offset
        if let shared = vtables.first(where: { $0.bytes == vtable }) {
            vtableOffset = shared.offset
        } else {
            reversed.append(contentsOf: vtable.reversed())
            vtableOffset = reversed.count
            vtables.append((vtable, vtableOffset))
        }
        reversed.replaceSubrange(table - 4..<table, with: Self.bytes(Int32(vtableOffset - table)).reversed())
        return table
    }

    /// The finished buffer, with `root` as its root table.
    mutating func finish(root: Offset) -> [UInt8] {
        align(maxAlignment, after: 4)
        push(reference: root)
        return reversed.reversed()
    }
}
