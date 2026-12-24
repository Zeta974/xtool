import SwiftUI
import UIKit

@main
struct AssetKindsProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ProbeView()
        }
    }
}

private let slicedNames = ["NinePartStretch", "NinePartTile", "ThreePartH", "ThreePartV", "NinePartAlign"]
private let pdfNames = ["PDFRaster", "PDFVector", "PDFTemplate"]
private let dataNames = ["JSONData", "BinaryData", "TextData", "PerIdiomData"]

struct ProbeView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Resizable images (stretched to 120x60)") {
                    ForEach(slicedNames, id: \.self) { name in
                        HStack {
                            Image(name).resizable().frame(width: 120, height: 60)
                            Text(name).font(.caption)
                        }
                    }
                }
                Section("PDF images (natural size, then 4x)") {
                    ForEach(pdfNames, id: \.self) { name in
                        HStack {
                            Image(name)
                            Image(name).resizable().frame(width: 80, height: 40).foregroundStyle(.orange)
                            Text(name).font(.caption)
                        }
                    }
                }
                Section("Data sets") {
                    ForEach(dataNames, id: \.self) { name in
                        VStack(alignment: .leading) {
                            Text(name)
                            Text(describe(name)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("AssetKindsProbe")
        }
    }

    private func describe(_ name: String) -> String {
        guard let asset = NSDataAsset(name: name) else { return "missing" }
        let text = String(decoding: asset.data.prefix(40), as: UTF8.self)
        return "\(asset.data.count) bytes, \(asset.typeIdentifier): \(text)"
    }
}
