import Foundation
import Testing
@testable import AssetKit

@Suite("BOMWriter")
struct BOMWriterTests {
    @Test("Header has BOMStore magic and points to non-zero index/vars")
    func headerLayout() {
        var bom = BOMWriter()
        let id = bom.addBlock(Data([0xAA, 0xBB, 0xCC]))
        bom.setVariable("DEMO", blockID: id)
        let data = bom.finalize()
        let bytes = [UInt8](data)
        #expect(Array(bytes.prefix(8)) == Array("BOMStore".utf8))
        // version is BE u32 at 0x08
        #expect(bytes[8...11] == [0, 0, 0, 1])
        // numberOfBlocks is BE u32 at 0x0C; block 0 doesn't count
        #expect(bytes[12...15] == [0, 0, 0, 1])
        let indexOff = readU32BE(data, 0x10)
        let varsOff = readU32BE(data, 0x18)
        #expect(varsOff == 528)
        #expect(indexOff > varsOff)
        #expect(indexOff % 16 == 0)
        #expect(data.count == Int(indexOff) + 4 + 256 * 8 + 20)
    }

    @Test("Tree round-trip: parse our own output structurally")
    func treeRoundTrip() {
        var bom = BOMWriter()
        let entries: [BOMTree.Entry] = [
            .init(key: Data("alpha".utf8), value: Data([0x01])),
            .init(key: Data("bravo".utf8), value: Data([0x02])),
            .init(key: Data("charlie".utf8), value: Data([0x03])),
        ]
        let tree = BOMTree(in: &bom)
        tree.fill(entries, in: &bom)
        bom.setVariable("TREE", blockID: tree.headerID)
        let data = bom.finalize()

        // Find the tree header block via the variables table
        let varsOff = Int(readU32BE(data, 0x18))
        let varsCount = Int(readU32BE(data, varsOff))
        var cursor = varsOff + 4
        var treeID: UInt32 = 0
        for _ in 0..<varsCount {
            let blockID = readU32BE(data, cursor)
            cursor += 4
            let nameLen = Int(data[data.index(data.startIndex, offsetBy: cursor)])
            cursor += 1
            let nameRange = cursor..<(cursor + nameLen)
            let name = String(decoding: data[nameRange.lowerBound..<nameRange.upperBound], as: UTF8.self)
            cursor += nameLen
            if name == "TREE" {
                treeID = blockID
            }
        }
        #expect(treeID != 0)

        // Parse block index to find the tree header block bytes
        let indexOff = Int(readU32BE(data, 0x10))
        let blockCount = Int(readU32BE(data, indexOff))
        var blocks: [(Int, Int)] = []
        for i in 0..<blockCount {
            let addr = Int(readU32BE(data, indexOff + 4 + i * 8))
            let len = Int(readU32BE(data, indexOff + 4 + i * 8 + 4))
            blocks.append((addr, len))
        }
        let (treeAddr, treeLen) = blocks[Int(treeID)]
        #expect(treeLen >= 21)
        let treeMagic = readU32BE(data, treeAddr)
        #expect(treeMagic == BOMTree.treeMagic)
        let leafBlockID = Int(readU32BE(data, treeAddr + 8))
        let (leafAddr, _) = blocks[leafBlockID]
        // leaf header: isLeaf u16, count u16
        let isLeaf = readU16BE(data, leafAddr)
        let count = readU16BE(data, leafAddr + 2)
        #expect(isLeaf == 1)
        #expect(count == 3)
    }

    @Test("A leaf splits at its 511th entry, and the new nodes follow that entry")
    func treeSplit() {
        var bom = BOMWriter()
        let tree = BOMTree(in: &bom) // blocks 1 and 2
        tree.fill((0..<511).map { index in
            BOMTree.Entry(key: Data([UInt8(index >> 8), UInt8(index & 0xFF)]), value: Data([1]))
        }, in: &bom)
        let data = bom.finalize()
        let index = Int(readU32BE(data, 0x10)) + 4
        func block(_ id: UInt32) -> Int { Int(readU32BE(data, index + Int(id) * 8)) }

        let (left, right, root) = (block(2), block(1025), block(1026))
        #expect(readU32BE(data, block(1) + 8) == 1026)
        #expect(readU16BE(data, left) == 1 && readU16BE(data, left + 2) == 256)
        #expect(readU32BE(data, left + 4) == 1025)
        #expect(readU16BE(data, right) == 1 && readU16BE(data, right + 2) == 255)
        #expect(readU32BE(data, right + 8) == 2)
        // One separator: the left leaf and the block of its last key, then the right leaf.
        #expect(readU16BE(data, root) == 0 && readU16BE(data, root + 2) == 1)
        #expect(readU32BE(data, root + 12) == 2)
        #expect(readU32BE(data, root + 16) == 3 + 255 * 2)
        #expect(readU32BE(data, root + 20) == 1025)
        #expect(readU16BE(data, root + 24) == 255)
    }

    private func readU32BE(_ data: Data, _ offset: Int) -> UInt32 {
        let b0 = UInt32(data[data.index(data.startIndex, offsetBy: offset)])
        let b1 = UInt32(data[data.index(data.startIndex, offsetBy: offset + 1)])
        let b2 = UInt32(data[data.index(data.startIndex, offsetBy: offset + 2)])
        let b3 = UInt32(data[data.index(data.startIndex, offsetBy: offset + 3)])
        return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
    }

    private func readU16BE(_ data: Data, _ offset: Int) -> UInt16 {
        let b0 = UInt16(data[data.index(data.startIndex, offsetBy: offset)])
        let b1 = UInt16(data[data.index(data.startIndex, offsetBy: offset + 1)])
        return (b0 << 8) | b1
    }
}
