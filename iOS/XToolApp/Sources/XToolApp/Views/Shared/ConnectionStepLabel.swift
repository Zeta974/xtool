import SwiftUI

/// Says what to do while xtool connects to this iPhone without Wi-Fi.
struct ConnectionStepLabel: View {
    var step: ConnectionStep

    var body: some View {
        switch step {
        case .turnOffMobileData(let orHotspot):
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Turn off mobile data in Control Center")
                    Text("""
                    iOS only lets xtool connect to this iPhone while it's off. Keep LocalDevVPN on. \
                    xtool goes on by itself and tells you when to turn it back on.
                    """)
                    .font(.footnote).foregroundStyle(.secondary)
                    if orHotspot {
                        Text("Or turn on Personal Hotspot instead, and leave mobile data on.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "antenna.radiowaves.left.and.right.slash")
            }
        case .turnOnMobileData:
            Label("Connected. Turn mobile data back on.", systemImage: "antenna.radiowaves.left.and.right")
        case .switchingMobileData:
            Label("Switching mobile data with your shortcuts…", systemImage: "square.2.layers.3d")
        }
    }
}
