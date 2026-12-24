/// RC2 decryption (RFC 2268). Keychain Access protects the certificates in .p12 files with it.
struct RC2 {
    private let subkeys: [UInt16]

    /// All bits of `key` count.
    init(key: [UInt8]) {
        precondition(1...128 ~= key.count)
        var bytes = key + [UInt8](repeating: 0, count: 128 - key.count)
        for index in key.count..<128 {
            bytes[index] = Self.table[Int(bytes[index - 1] &+ bytes[index - key.count])]
        }
        bytes[128 - key.count] = Self.table[Int(bytes[128 - key.count])]
        for index in (0..<128 - key.count).reversed() {
            bytes[index] = Self.table[Int(bytes[index + 1] ^ bytes[index + key.count])]
        }
        subkeys = (0..<64).map { UInt16(bytes[2 * $0]) | UInt16(bytes[2 * $0 + 1]) << 8 }
    }

    func decrypt(_ block: UInt64) -> UInt64 {
        // Four 16-bit words, low byte first
        var words = (0..<4).map { UInt16(truncatingIfNeeded: block >> UInt64(48 - 16 * $0)).byteSwapped }
        var next = 63
        for round in 0..<16 {
            for index in (0..<4).reversed() {
                let shift = [1, 2, 3, 5][index]
                let (one, two, three) = (words[(index + 3) % 4], words[(index + 2) % 4], words[(index + 1) % 4])
                let word = words[index] >> shift | words[index] << (16 - shift)
                words[index] = word &- subkeys[next] &- (one & two) &- (~one & three)
                next -= 1
            }
            if round == 4 || round == 10 {
                for index in (0..<4).reversed() {
                    words[index] &-= subkeys[Int(words[(index + 3) % 4] & 63)]
                }
            }
        }
        return words.reduce(0) { $0 << 16 | UInt64($1.byteSwapped) }
    }

    private static let table: [UInt8] = [
        217, 120, 249, 196, 25, 221, 181, 237, 40, 233, 253, 121, 74, 160, 216, 157,
        198, 126, 55, 131, 43, 118, 83, 142, 98, 76, 100, 136, 68, 139, 251, 162,
        23, 154, 89, 245, 135, 179, 79, 19, 97, 69, 109, 141, 9, 129, 125, 50,
        189, 143, 64, 235, 134, 183, 123, 11, 240, 149, 33, 34, 92, 107, 78, 130,
        84, 214, 101, 147, 206, 96, 178, 28, 115, 86, 192, 20, 167, 140, 241, 220,
        18, 117, 202, 31, 59, 190, 228, 209, 66, 61, 212, 48, 163, 60, 182, 38,
        111, 191, 14, 218, 70, 105, 7, 87, 39, 242, 29, 155, 188, 148, 67, 3,
        248, 17, 199, 246, 144, 239, 62, 231, 6, 195, 213, 47, 200, 102, 30, 215,
        8, 232, 234, 222, 128, 82, 238, 247, 132, 170, 114, 172, 53, 77, 106, 42,
        150, 26, 210, 113, 90, 21, 73, 116, 75, 159, 208, 94, 4, 24, 164, 236,
        194, 224, 65, 110, 15, 81, 203, 204, 36, 145, 175, 80, 161, 244, 112, 57,
        153, 124, 58, 133, 35, 184, 180, 122, 252, 2, 54, 91, 37, 85, 151, 49,
        45, 93, 250, 152, 227, 138, 146, 174, 5, 223, 41, 16, 103, 108, 186, 201,
        211, 0, 230, 207, 225, 158, 168, 44, 99, 22, 1, 63, 88, 226, 137, 169,
        13, 56, 52, 27, 171, 51, 255, 176, 187, 72, 12, 95, 185, 177, 205, 46,
        197, 243, 219, 71, 229, 165, 156, 119, 10, 166, 32, 104, 254, 127, 193, 173,
    ]
}
