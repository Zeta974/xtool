import SwiftUI
import UIKit

@main
struct PhotoProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ProbeView()
        }
    }
}

private let turned = ["JPEG", "HEIC"].flatMap { kind in (1...8).map { "\(kind)\($0)" } } + ["PNG1", "PNG3", "PNG6", "PNG7"]
private let kinds = [
    "JPEGPlain", "JPEGGray", "JPEGCMYK", "JPEGProgressive", "JPEGP3", "JPEGLarge",
    "HEICPlain", "HEICExtension", "HEICGray", "HEICP3", "HEICLarge", "HEICAlpha",
]

/// Each photo should show a white F on blue, red at the top left and green at the bottom right.
struct ProbeView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Turned") { ForEach(turned, id: \.self, content: PhotoRow.init) }
                Section("Kinds of files") { ForEach(kinds, id: \.self, content: PhotoRow.init) }
            }
            .navigationTitle("PhotoProbe")
        }
    }
}

private struct PhotoRow: View {
    var name: String

    var body: some View {
        HStack {
            // A turned photo that isn't turned back is stretched here, so it can't be missed.
            Image(name).resizable().frame(width: 96, height: 64)
            VStack(alignment: .leading) {
                Text(name)
                Text(details).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
        }
    }

    private var details: String {
        guard let image = UIImage(named: name) else { return "missing" }
        let stored = image.cgImage.map { "\($0.width)x\($0.height)" } ?? "?"
        return "\(Int(image.size.width))x\(Int(image.size.height)) stored \(stored) turned \(image.imageOrientation.rawValue)"
    }
}
