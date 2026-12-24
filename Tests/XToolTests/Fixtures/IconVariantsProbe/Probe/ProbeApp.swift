import SwiftUI

@main
struct ProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}

struct ProbeView: View {
    @State private var status = "Pick an icon, then look at the Home Screen."

    private let icons: [(name: String?, label: String)] = [
        (nil, "AppIcon: circle; dark and tinted versions"),
        ("IconStar", "IconStar: square; dark and tinted versions"),
        ("IconPlain", "IconPlain: cross; one version"),
    ]

    var body: some View {
        List {
            Section("App icon") {
                ForEach(icons, id: \.label) { icon in
                    Button(icon.label) { choose(icon.name) }
                }
            }
            Section("Result") {
                Text(status)
                Text("Alternate icons: \(UIApplication.shared.supportsAlternateIcons ? "supported" : "not supported")")
            }
        }
    }

    private func choose(_ name: String?) {
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(name)
                status = "Now using \(name ?? "AppIcon")"
            } catch {
                status = "Failed: \(error.localizedDescription)"
            }
        }
    }
}
