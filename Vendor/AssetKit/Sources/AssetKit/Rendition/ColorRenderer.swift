import Foundation

enum ColorRenderer {
    static func renditions(for set: LoadedColorSet) throws -> [Rendition] {
        var out: [Rendition] = []
        for entry in set.contents.colors {
            // A system color can be named per platform; only iOS's applies.
            if let platform = entry.color.platform, platform != "ios" { continue }
            let body = try entry.color.body(appearances: entry.appearances)
            let appearance = Appearance.keyValue(entry.appearances)
            out.append(Rendition(
                name: set.name,
                idiom: entry.idiom,
                scale: nil,
                appearance: appearance,
                gamut: entry.displayGamut,
                body: .color(body)
            ))
        }
        return out
    }
}
