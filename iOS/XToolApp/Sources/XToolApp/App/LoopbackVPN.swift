import UIKit

/// LocalDevVPN, a VPN that goes nowhere: it lets an iPhone connect to its own services.
@MainActor
enum LoopbackVPN {
    static let appStore = URL(string: "https://apps.apple.com/app/id6755608044")!
    static let projectPage = URL(string: "https://github.com/jkcoxson/LocalDevVPN")!

    /// LocalDevVPN turns itself on, then opens `xtool://` to come back here.
    private static let enable = URL(string: "localdevvpn://enable?scheme=xtool")!

    /// Turns the VPN on and waits until xtool is back on screen. False when LocalDevVPN isn't installed.
    static func turnOn() async -> Bool {
        guard await UIApplication.shared.open(enable) else { return false }
        // The first time, iOS asks whether LocalDevVPN may add a VPN: leave time for that.
        for _ in 0..<60 {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled || UIApplication.shared.applicationState == .active { break }
        }
        return true
    }
}
