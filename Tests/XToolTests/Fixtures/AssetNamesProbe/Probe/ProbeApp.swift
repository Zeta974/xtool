import SwiftUI
import UIKit

@main
struct AssetNamesProbeApp: App {
    var body: some Scene {
        WindowGroup {
            List {
                row("Image(.logo)") { Image(.logo) }
                row("Image(.myIcon2)") { Image(.myIcon2) }
                row("Image(uiImage: UIImage(resource: .logo))") { Image(uiImage: UIImage(resource: .logo)) }
                row("Image(.Space.inner)") { Image(.Space.inner) }
                row("Color(.brand)") { Color(.brand).frame(width: 40, height: 40) }
                row("Color.brand") { Color.brand.frame(width: 40, height: 40) }
                row("Color(uiColor: .brand)") { Color(uiColor: .brand).frame(width: 40, height: 40) }
            }
        }
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack {
            Text(title).font(.caption.monospaced())
            Spacer()
            content()
        }
    }
}
