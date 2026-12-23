import Dependencies
import Foundation
import Observation

/// The paired devices, and which of them are on the network right now.
@MainActor
@Observable
final class DeviceController {
    private(set) var paired: [PairedDevice] = []
    private(set) var found: [String: FoundDevice] = [:]
    private(set) var isSearching = false
    private(set) var hasSearched = false
    var error: String?

    /// The device to install on and read logs from.
    var selectedUDID: String? {
        didSet { UserDefaults.standard.set(selectedUDID, forKey: Self.selectedKey) }
    }

    @ObservationIgnored @Dependency(\.devices) private var client
    @ObservationIgnored private var names = DeviceNames()

    private static let selectedKey = "devices.selected"

    init() {
        selectedUDID = UserDefaults.standard.string(forKey: Self.selectedKey)
        reload()
    }

    var isAvailable: Bool { client.isAvailable }

    var selected: PairedDevice? { paired.first { $0.udid == selectedUDID } }

    func name(of udid: String) -> String {
        found[udid]?.name ?? names[udid] ?? paired.first { $0.udid == udid }?.name
            ?? String(localized: "iPhone …\(String(udid.suffix(4)))")
    }

    func reload() {
        paired = client.paired()
        if selected == nil { selectedUDID = paired.first?.udid }
    }

    /// Looks for the devices if there's one whose name isn't known, e.g. after the app was reinstalled.
    func findNames() async {
        if paired.contains(where: { names[$0.udid] == nil && $0.name == nil }) { await search() }
    }

    /// Uses a device that was just paired from its settings.
    func didPair(_ device: PairedDevice) {
        found[device.udid] = nil
        error = nil
        reload()
        selectedUDID = device.udid
    }

    /// Reads a pairing file the person picked, e.g. from Files or AirDrop.
    func importPairing(from url: URL) {
        do {
            let device = try client.importPairing(url.readingSecurityScoped { try Data(contentsOf: $0) })
            reload()
            selectedUDID = device.udid
            error = nil
        } catch {
            self.error = error.userMessage
        }
    }

    func forget(_ udid: String) {
        do {
            try client.forget(udid)
            found[udid] = nil
            names[udid] = nil
            reload()
        } catch {
            self.error = error.userMessage
        }
    }

    func setAddress(_ address: String, for udid: String) {
        do {
            try client.setAddress(address.trimmingCharacters(in: .whitespaces), udid)
            error = nil
            reload()
        } catch {
            self.error = error.userMessage
        }
    }

    func search() async {
        guard !isSearching, !paired.isEmpty else { return }
        isSearching = true
        defer {
            isSearching = false
            hasSearched = true
        }
        do {
            let devices = try await client.find()
            found = Dictionary(devices.map { ($0.udid, $0) }) { first, _ in first }
            for device in devices {
                if let name = device.name { names[device.udid] = name }
            }
            error = nil
            reload()
        } catch {
            self.error = error.userMessage
        }
    }

    /// Makes sure the selected device was found, looking for it when needed.
    func prepareSelected() async throws -> String {
        guard let selected else { throw DeviceError.noDevice }
        // Look again after a problem too: it may be gone.
        if found[selected.udid].map({ $0.problem != nil }) ?? true { await search() }
        if found[selected.udid]?.needsVPN == true {
            guard await LoopbackVPN.turnOn() else { throw DeviceError.noVPN }
            // The VPN takes a moment to connect.
            for _ in 0..<3 where found[selected.udid]?.needsVPN != false { await search() }
        }
        guard let device = found[selected.udid] else { throw DeviceError.notFound(name(of: selected.udid)) }
        if let problem = device.problem { throw DeviceError.refused(name(of: selected.udid), problem) }
        return selected.udid
    }

    /// Looks again next time, e.g. after a connection failed.
    func markLost(_ udid: String) {
        found[udid] = nil
    }
}

enum DeviceError: LocalizedError {
    case noDevice
    case notFound(String)
    case refused(String, String)
    case noVPN

    var errorDescription: String? {
        switch self {
        case .noDevice:
            String(localized: "Add a device in Settings › Devices first.")
        case .notFound(let name):
            String(localized: """
            \(name) wasn't found on the network. Unlock it, and check that both devices are on the \
            same Wi-Fi and that xtool may use the local network (iOS Settings › Privacy & Security).
            """)
        case .refused(let name, let problem):
            String(localized: "\(name) refused the connection: \(problem)")
        case .noVPN:
            String(localized: """
            To reach this iPhone, xtool needs the free app LocalDevVPN. Settings › Devices › this \
            iPhone › Turn on LocalDevVPN shows where to get it.
            """)
        }
    }
}

extension URL {
    /// Runs `body` with access to a file picked outside the app's container.
    func readingSecurityScoped<T>(_ body: (URL) throws -> T) rethrows -> T {
        let accessing = startAccessingSecurityScopedResource()
        defer { if accessing { stopAccessingSecurityScopedResource() } }
        return try body(self)
    }
}
