import Foundation

/// The bytes of a `.omo` file: big-endian integers, aligned from the start of the file.
struct OptimizedModelData {
    private(set) var data = Data()
    var count: Int { data.count }

    mutating func raw(_ bytes: some Sequence<UInt8>) { data.append(contentsOf: bytes) }
    mutating func byte(_ value: UInt8) { data.append(value) }
    mutating func zeros(_ count: Int) { data.append(Data(count: count)) }
    mutating func align(_ size: Int) { zeros((size - count % size) % size) }

    mutating func short(_ value: Int) {
        withUnsafeBytes(of: UInt16(truncatingIfNeeded: value).bigEndian) { raw($0) }
    }

    mutating func int(_ value: Int) {
        align(4)
        withUnsafeBytes(of: Int32(truncatingIfNeeded: value).bigEndian) { raw($0) }
    }

    mutating func long(_ value: Int64) {
        align(8)
        withUnsafeBytes(of: value.bigEndian) { raw($0) }
    }

    mutating func optionalLong(_ value: Int64?) {
        long(value == nil ? 0 : 1)
        if let value { long(value) }
    }

    /// An archived array: Core Data makes an NSArray in place from it.
    mutating func array(_ values: [Int]) {
        align(8)
        zeros(20)
        int(values.count)
        for value in values { long(Int64(value)) }
    }

    /// The same for objects that could be missing.
    mutating func optionalArray(_ values: [Int]) {
        align(8)
        zeros(20)
        int(values.count)
        for value in values { optionalLong(Int64(value)) }
    }

    /// `DEADBEEF` twice, which Core Data checks after each block.
    mutating func endBlock() {
        raw([0xEF, 0xBE, 0xAD, 0xDE, 0xEF, 0xBE, 0xAD, 0xDE])
    }

    mutating func replaceInts(_ values: [Int], at offset: Int) {
        for (index, value) in values.enumerated() {
            let start = data.startIndex + offset + 4 * index
            withUnsafeBytes(of: Int32(truncatingIfNeeded: value).bigEndian) {
                data.replaceSubrange(start..<start + 4, with: $0)
            }
        }
    }

    // MARK: Tables

    mutating func utf16Table(_ strings: [String]) {
        int(strings.count)
        for string in strings {
            let units = Array(string.utf16)
            int(units.count * 2)
            int(0)
            for unit in units { withUnsafeBytes(of: unit.littleEndian) { raw($0) } }
        }
    }

    mutating func asciiTable(_ strings: [String]) {
        int(strings.count)
        for string in strings {
            align(8)
            zeros(12)
            int(string.utf8.count)
            zeros(8)
            raw(string.utf8)
            byte(0)
        }
    }

    mutating func dataTable(_ items: [Data]) {
        int(items.count)
        for item in items {
            align(8)
            zeros(16)
            int(item.count)
            zeros(4)
            raw(item)
        }
    }

    /// A table that finds the position of a name in a list: Core Data's "known keys" strategy.
    mutating func lookupTable(_ names: [String], indexes: [Int]) {
        let rows = KnownKeysTable.rows(for: names)
        align(8)
        zeros(40)
        int(names.count)
        int(rows.count + 1)
        zeros(8 * (rows.count + 1))
        for row in rows {
            align(8)
            int(row.operation)
            int(0)
            for value in [row.first, row.lower, row.last, row.upper] + row.targets { short(value) }
        }
        for index in indexes { long(Int64(index)) }
    }
}

/// The program Core Data generates to look a name up: a tree of switches, the first on the
/// name's length and the others on one of its characters.
enum KnownKeysTable {
    /// Goes to `targets[value - first]` for values from `first` through `last`, to `lower` below
    /// and to `upper` above. A target is the number of a name, or minus the number of a row.
    struct Row: Equatable {
        /// 1 to switch on the length, position * 8192 + 9 to switch on a character.
        var operation: Int
        var first: Int
        var lower = 0
        var last: Int
        var upper = 0
        var targets: [Int]
    }

    static func rows(for names: [String]) -> [Row] {
        guard !names.isEmpty else { return [] }
        let keys = names.map { Array($0.utf8) }
        var rows: [Row] = []

        func target(_ group: [Int]) -> Int {
            if group.count == 1 { return group[0] }
            let row = rows.count
            let position = bestPosition(for: group.map { keys[$0] })
            addRow(group, operation: position * 8192 + 9) { Int(keys[$0][position]) }
            return -row
        }
        func addRow(_ group: [Int], operation: Int, value: (Int) -> Int) {
            let branches = Dictionary(grouping: group, by: value).sorted { $0.key < $1.key }
            let (lowest, highest) = (branches[0].key, max(branches.last!.key, 1))
            let row = rows.count
            rows.append(Row(
                operation: operation, first: lowest + 1, last: highest - 1,
                targets: Array(repeating: 0, count: max(0, highest - lowest - 1))
            ))
            let lower = target(branches[0].value)
            rows[row].lower = lower
            guard branches.count > 1 else {
                rows[row].upper = lower
                return
            }
            let upper = target(branches.last!.value)
            rows[row].upper = upper
            for branch in branches.dropFirst().dropLast() {
                let middle = target(branch.value)
                rows[row].targets[branch.key - lowest - 1] = middle
            }
        }
        addRow(Array(keys.indices), operation: 1) { keys[$0].count }
        return rows
    }

    /// The character that tells most names of the same length apart, going through them in order.
    private static func bestPosition(for keys: [[UInt8]]) -> Int {
        var best = (count: 1, position: 0)
        for position in keys[0].indices {
            let count = 1 + zip(keys, keys.dropFirst()).filter { $0[position] != $1[position] }.count
            if count == keys.count { return position }
            if count > best.count { best = (count, position) }
        }
        return best.position
    }
}
