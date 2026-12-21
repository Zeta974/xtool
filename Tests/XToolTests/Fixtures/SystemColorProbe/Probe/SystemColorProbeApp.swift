import SwiftUI
import UIKit

@main
struct SystemColorProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ProbeView()
        }
    }
}

struct ProbeView: View {
    @State private var dark = false

    var body: some View {
        NavigationStack {
            List {
                Toggle("Dark appearance", isOn: $dark)
                ForEach(colorSetNames, id: \.self) { name in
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
            .navigationTitle("SystemColorProbe")
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func describe(_ name: String) -> String {
        guard let color = UIColor(named: name) else { return "missing" }
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%.3f %.3f %.3f %.3f", r, g, b, a)
    }
}
