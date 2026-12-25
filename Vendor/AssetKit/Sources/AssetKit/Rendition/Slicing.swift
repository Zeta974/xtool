import Foundation

/// A resizable image (Xcode's Slices) and alignment insets, as actool stores them
/// (Xcode 26.6, AssetKindsProbe reference): the bitmap is cropped to the caps plus
/// `center` pixels taken right after the leading caps, the CSI layout says how the
/// center grows (stretch or tile), TVL 1001 lists the slice rectangles (origin at
/// the bottom left), and TVL 1003 holds the alignment insets.
struct Slicing: Sendable, Equatable {
    struct Rect: Sendable, Equatable {
        var x: UInt32, y: UInt32, width: UInt32, height: UInt32
    }

    /// CoreUI layout: 12 one part, 20/21 three-part horizontal tile/stretch,
    /// 23/24 three-part vertical tile/stretch, 30/31 nine-part tile/stretch.
    var layout: UInt16
    /// Slice rectangles, top row first, left to right.
    var rects: [Rect]

    /// Which columns and rows of an image are kept, and the slices they make.
    struct Cut {
        var slicing: Slicing
        var columns: [Int]
        var rows: [Int]

        /// Nil when the insets of `resizing` don't fit the image.
        init?(_ resizing: ImageSetContents.Resizing, width: UInt32, height: UInt32) {
            let insets = resizing.capInsets ?? .init()
            let tile = resizing.center?.mode == "tile"
            let horizontal = resizing.mode != "3-part-vertical"
            let vertical = resizing.mode != "3-part-horizontal"
            let left = horizontal ? max(insets.left ?? 0, 0) : 0
            let right = horizontal ? max(insets.right ?? 0, 0) : 0
            let top = vertical ? max(insets.top ?? 0, 0) : 0
            let bottom = vertical ? max(insets.bottom ?? 0, 0) : 0
            let w = Int(width), h = Int(height)
            let centerW = horizontal ? max(resizing.center?.width ?? 1, 1) : w
            let centerH = vertical ? max(resizing.center?.height ?? 1, 1) : h
            guard left + centerW + right <= w || !horizontal, top + centerH + bottom <= h || !vertical,
                  left + right < w || !horizontal, top + bottom < h || !vertical else { return nil }

            columns = horizontal ? Array(0..<left + centerW) + Array(w - right..<w) : Array(0..<w)
            rows = vertical ? Array(0..<top + centerH) + Array(h - bottom..<h) : Array(0..<h)

            // Column and row bands; rows are listed top first but y counts from the bottom.
            let l = UInt32(left), r = UInt32(right), cw = UInt32(centerW)
            let t = UInt32(top), b = UInt32(bottom), ch = UInt32(centerH)
            let cols: [(start: UInt32, size: UInt32)]
            if horizontal {
                cols = [(0, l), (l, cw), (l + cw, r)]
            } else {
                cols = [(0, UInt32(columns.count))]
            }
            let bands: [(start: UInt32, size: UInt32)]
            if vertical {
                bands = [(b + ch, t), (b, ch), (0, b)]
            } else {
                bands = [(0, UInt32(rows.count))]
            }
            let rects = bands.flatMap { band in
                cols.map { Rect(x: $0.start, y: band.start, width: $0.size, height: band.size) }
            }
            let layout: UInt16
            switch (horizontal, vertical) {
            case (true, true): layout = tile ? 30 : 31
            case (true, false): layout = tile ? 20 : 21
            default: layout = tile ? 23 : 24
            }
            slicing = Slicing(layout: layout, rects: rects)
        }
    }

    /// Crops `pixels` (BGRA, `width` x `height`, top row first) to the caps and
    /// center of `resizing`. Returns nil when the insets don't fit the image.
    static func apply(
        _ resizing: ImageSetContents.Resizing,
        width: UInt32,
        height: UInt32,
        pixels: [UInt8],
        bytesPerPixel: Int = 4
    ) -> (slicing: Slicing, width: UInt32, height: UInt32, pixels: [UInt8])? {
        guard let cut = Cut(resizing, width: width, height: height) else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(cut.columns.count * cut.rows.count * bytesPerPixel)
        for y in cut.rows {
            for x in cut.columns {
                let o = (y * Int(width) + x) * bytesPerPixel
                out.append(contentsOf: pixels[o..<o + bytesPerPixel])
            }
        }
        return (cut.slicing, UInt32(cut.columns.count), UInt32(cut.rows.count), out)
    }
}

/// Alignment insets in pixels: left, top, right, bottom.
struct AlignmentInsets: Sendable, Equatable {
    var left: UInt32 = 0, top: UInt32 = 0, right: UInt32 = 0, bottom: UInt32 = 0

    init(left: UInt32 = 0, top: UInt32 = 0, right: UInt32 = 0, bottom: UInt32 = 0) {
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }

    init(_ insets: ImageSetContents.Insets) {
        left = UInt32(max(insets.left ?? 0, 0))
        top = UInt32(max(insets.top ?? 0, 0))
        right = UInt32(max(insets.right ?? 0, 0))
        bottom = UInt32(max(insets.bottom ?? 0, 0))
    }
}
