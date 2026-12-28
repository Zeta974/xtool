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
    /// What the person has to do now, while xtool connects to this iPhone.
    private(set) var step: ConnectionStep?
    /// How reaching this iPhone without a VPN went last time.
    private(set) var directStatus: String?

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
    /// Whether that's the iPhone this app runs on
    var isThisDeviceSelected: Bool {
        guard let selected else { return false }
        return isThisDevice(selected)
    }
    /// The iPhone this app runs on, as far as that's known
    var thisDevice: PairedDevice? { paired.first(where: isThisDevice) }

    private func isThisDevice(_ device: PairedDevice) -> Bool {
        device.isThisDevice || found[device.udid]?.isDirect == true
    }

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

    /// Forgets a device, or only one of its pairings.
    func forget(_ udid: String, _ pairings: Set<PairedDevice.Pairing> = Set(PairedDevice.Pairing.allCases)) {
        do {
            try client.forget(udid, pairings)
            found[udid] = nil
            reload()
            if !paired.contains(where: { $0.udid == udid }) { names[udid] = nil }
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
        directStatus = await client.directStatus()
    }

    /// Makes sure the selected device was found, looking for it when needed.
    func prepareSelected() async throws -> String {
        guard let selected else { throw DeviceError.noDevice }
        if let device = found[selected.udid], selected.isThisDevice || device.isDirect {
            // The connection may be gone since, or the iPhone may be on another network.
            found[selected.udid] = try? await client.findThisDevice(selected.udid)
        }
        // Look again after a problem too: it may be gone.
        if found[selected.udid].map({ $0.problem != nil }) ?? true { await search() }
        if found[selected.udid]?.needsVPN == true {
            guard await LoopbackVPN.turnOn() else { throw DeviceError.noVPN }
            // The VPN takes a moment to connect.
            for _ in 0..<3 where found[selected.udid]?.needsVPN != false { await search() }
        }
        if found[selected.udid]?.needsMobileDataOff == true {
            try await connectWithMobileDataOff(selected)
        }
        guard let device = found[selected.udid] else { throw DeviceError.notFound(name(of: selected.udid)) }
        if let problem = device.problem { throw DeviceError.refused(name(of: selected.udid), problem) }
        return selected.udid
    }

    /// Finds the selected device if that works without the person: no VPN to turn on, no mobile data to turn off.
    func reachSelectedQuietly() async -> String? {
        guard let selected, !isSearching else { return nil }
        let oldError = error
        defer { error = oldError }
        if let device = try? await client.findThisDevice(selected.udid) {
            found[selected.udid] = device
        } else {
            await search()
        }
        guard let device = found[selected.udid], device.problem == nil, !device.needsVPN, !device.needsMobileDataOff
        else { return nil }
        return selected.udid
    }

    /// Connects to a device, and reports what's wrong in `error`.
    func connect(to udid: String) async {
        selectedUDID = udid
        do {
            _ = try await prepareSelected()
            error = nil
        } catch {
            self.error = error.userMessage
        }
    }

    /// Connects to this iPhone while mobile data is off for a moment. The connection stays when
    /// it's back on.
    private func connectWithMobileDataOff(_ device: PairedDevice) async throws {
        defer { step = nil }
        var usesShortcut = MobileData.isShortcutReady
        // Leaving for the Shortcuts app mustn't cut the connection.
        let background = BackgroundTime()
        background.begin("Mobile data") {}
        defer { background.end() }

        if usesShortcut {
            step = .switchingMobileData
            usesShortcut = await MobileData.turnOff()
        }
        if !usesShortcut {
            step = .turnOffMobileData(orHotspot: device.pairings.contains(.usb))
        }
        let result: Result<Void, any Error>
        do {
            result = .success(try await waitUntilReachable(device.udid, for: usesShortcut ? 20 : 120))
        } catch {
            result = .failure(error)
        }

        // Also after a failure, or when the person pressed Stop.
        if usesShortcut {
            step = .switchingMobileData
            usesShortcut = await MobileData.turnOn()
        }
        try result.get()
        if await !MobileData.isOnline() {
            if !usesShortcut { step = .turnOnMobileData }
            await MobileData.waitUntilOnline(seconds: usesShortcut ? 20 : 120)
        }
        try Task.checkCancellation()
    }

    private func waitUntilReachable(_ udid: String, for seconds: Int) async throws {
        let end = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < end {
            if let device = try await client.findThisDevice(udid) {
                found[udid] = device
                if let name = device.name { names[udid] = name }
                if !device.needsMobileDataOff, !device.needsVPN {
                    reload()
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw DeviceError.mobileDataStillOn
    }

    /// Looks again next time, e.g. after a connection failed.
    func markLost(_ udid: String) {
        found[udid] = nil
    }
}

enum ConnectionStep: Hashable {
    /// Turning on Personal Hotspot instead works too when `orHotspot`.
    case turnOffMobileData(orHotspot: Bool)
    case turnOnMobileData
    /// The shortcut does it.
    case switchingMobileData
}

enum DeviceError: LocalizedError {
    case mobileDataStillOn
    case noDevice
    case notFound(String)
    case refused(String, String)
    case noVPN

    var errorDescription: String? {
        switch self {
        case .mobileDataStillOn:
            String(localized: """
            iOS doesn't let xtool connect to this iPhone while mobile data is on without Wi-Fi. Turn mobile \
            data off when xtool asks, keep LocalDevVPN on, and try again. Joining any Wi-Fi works too.
            """)
        case .noDevice:
            String(localized: "Add a device in Settings › Devices first.")
        case .notFound(let name):
            String(localized: """
            \(name) wasn't found on the network. Unlock it, and check that both devices are on the \
            same Wi-Fi and that xtool may use the local network (iOS Settings › Privacy & Security). \
            If it's this iPhone and it was paired over USB, join Wi-Fi or turn on Personal Hotspot.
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
