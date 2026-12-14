import SwiftUI
import UIKit

@main
struct ColorProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ProbeView()
        }
    }
}

private let colorNames = [
    "AccentColor", "SRGBFloat", "SRGBHex", "SRGBInt", "SRGBAlpha", "DisplayP3", "GamutPair",
    "GrayGamma", "ExtendedSRGB", "ExtendedLinear", "ExtendedGray", "LightDark", "AnyLightDark",
    "HighContrast", "PerDevice", "SystemReference", "SystemLabelReference",
]

private let imageNames = [
    "PlainSRGB", "SRGBChunk", "GammaChunk", "P3Profile", "AdobeProfile", "GrayPNG",
    "GrayProfile", "Deep16", "Palette", "GamutImages", "Template", "Original", "TemplateSVG",
    "TemplateJPG",
]

struct ProbeView: View {
    @State private var dark = false

    var body: some View {
        NavigationStack {
            List {
                Section("Named colors") {
                    ForEach(colorNames, id: \.self) { name in
                        HStack {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color(name))
                                .frame(width: 60, height: 32)
                            VStack(alignment: .leading) {
                                Text(name)
                                Text(describe(name)).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Images (left half / right half)") {
                    ForEach(imageNames, id: \.self) { name in
                        HStack {
                            Image(name)
                                .resizable()
                                .interpolation(.none)
                                .frame(width: 64, height: 32)
                            Text(name)
                        }
                    }
                }
                Section("Accent") {
                    Button("Tinted button") {}
                    Toggle("Dark appearance", isOn: $dark)
                }
            }
            .navigationTitle("ColorProbe")
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func describe(_ name: String) -> String {
        guard let color = UIColor(named: name) else { return "missing" }
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        let space = resolved.cgColor.colorSpace?.name.map { $0 as String } ?? "?"
        return String(format: "%.3f %.3f %.3f %.3f ", r, g, b, a) + space.replacingOccurrences(of: "kCGColorSpace", with: "")
    }
}
