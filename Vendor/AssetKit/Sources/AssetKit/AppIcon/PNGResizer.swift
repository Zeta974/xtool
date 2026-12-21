import Foundation

/// Scales a single-size app icon's 1024 px master down to the sizes that sit next to
/// `Assets.car`, as Xcode does.
///
/// Worked out from an Xcode 26.6 build of a noise icon (AppIconProbe fixture): Lanczos-2
/// over corner-aligned samples, on premultiplied 8-bit pixels, horizontally then
/// vertically, with 14-bit integer weights. About 98% of the 120 and 152 px icons' samples
/// come out identical to Xcode's, the others are off by one. Smooth artwork differs less.
enum PNGResizer {
    struct Bitmap: Sendable, Hashable {
        var width: Int
        var height: Int
        /// Premultiplied sRGB BGRA, top row first.
        var pixels: [UInt8]
        /// See `BitmapBody.widePixels`. Not scaled: only the master's own rendition has it.
        var widePixels: [UInt8]?
    }

    static func decode(_ data: Data) throws -> Bitmap {
        let image = try PNGSource.decode(data)
        return Bitmap(
            width: Int(image.width), height: Int(image.height), pixels: image.pixelsBGRA, widePixels: image.widePixels
        )
    }

    static func resize(_ source: Bitmap, width: Int, height: Int) -> Bitmap {
        // Horizontal pass: `source.height` rows, each shrunk to `width` pixels.
        let horizontal = resample(
            source.pixels, lines: source.height, kernels: kernels(from: source.width, to: width),
            srcStep: 4, srcLineStep: source.width * 4, dstStep: 4, dstLineStep: width * 4
        )
        // Vertical pass: `width` columns, each shrunk to `height` pixels.
        let scaled = resample(
            horizontal, lines: width, kernels: kernels(from: source.height, to: height),
            srcStep: width * 4, srcLineStep: 4, dstStep: width * 4, dstLineStep: 4
        )
        return Bitmap(width: width, height: height, pixels: scaled)
    }

    /// The source samples a destination sample is made of.
    private struct Kernel {
        /// Position of the first sample; samples outside the image repeat its edge.
        var first: Int
        /// Fixed-point weights, `1 << weightBits` in total.
        var weights: [Int32]
    }

    private static let weightBits: Int32 = 14

    private static func kernels(from sourceCount: Int, to count: Int) -> [Kernel] {
        // The first and last samples of both images line up.
        let ratio = Double(sourceCount - 1) / Double(max(count - 1, 1))
        return (0..<count).map { index in
            let center = Double(index) * ratio
            let first = Int((center - 2 * ratio).rounded(.up))
            let last = Int((center + 2 * ratio).rounded(.down))
            let raw = (first...last).map { lanczos2((Double($0) - center) / ratio) }
            let one = Int32(1) << weightBits
            let scale = Double(one) / raw.reduce(0, +)
            var weights = raw.map { Int32(($0 * scale).rounded(.toNearestOrEven)) }
            // What rounding lost or added goes to the largest weight.
            let peak = weights.indices.max { weights[$0] < weights[$1] } ?? 0
            weights[peak] += one - weights.reduce(0, +)
            return Kernel(first: first, weights: weights)
        }
    }

    private static func lanczos2(_ x: Double) -> Double {
        let distance = abs(x)
        guard distance > 1e-6 else { return 1 }
        guard distance < 2 else { return 0 }
        let angle = Double.pi * x
        return 2 * sin(angle) * sin(angle / 2) / (angle * angle)
    }

    /// One separable pass along an axis. Steps are in bytes.
    private static func resample(
        _ src: [UInt8], lines: Int, kernels: [Kernel],
        srcStep: Int, srcLineStep: Int, dstStep: Int, dstLineStep: Int
    ) -> [UInt8] {
        let lastSample = src.count / (lines * 4) - 1
        let half = Int32(1) << (weightBits - 1)
        var dst = [UInt8](repeating: 0, count: lines * kernels.count * 4)
        src.withUnsafeBufferPointer { src in
            dst.withUnsafeMutableBufferPointer { dst in
                for (index, kernel) in kernels.enumerated() {
                    let offsets = kernel.weights.indices.map {
                        min(max(kernel.first + $0, 0), lastSample) * srcStep
                    }
                    for line in 0..<lines {
                        for channel in 0..<4 {
                            let base = line * srcLineStep + channel
                            var sum = half
                            for tap in offsets.indices {
                                sum += Int32(src[base + offsets[tap]]) * kernel.weights[tap]
                            }
                            dst[line * dstLineStep + index * dstStep + channel] =
                                UInt8(min(max(sum >> weightBits, 0), 255))
                        }
                    }
                }
            }
        }
        return dst
    }
}
