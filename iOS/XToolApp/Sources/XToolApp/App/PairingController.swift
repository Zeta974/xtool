import Dependencies
import Foundation
import Observation

/// Pairs with a device from its own Developer Mode settings (iOS 27), this iPhone included.
@MainActor
@Observable
final class PairingController {
    enum Phase: Equatable {
        case starting
        /// The device can pick `name` in its settings now.
        case waiting(name: String)
        case code(String)
        case paired(PairedDevice)
        case failed(String)
    }

    private(set) var phase: Phase = .starting
    /// Why the last try didn't work, while waiting for the next one.
    private(set) var hint: String?

    @ObservationIgnored @Dependency(\.devices) private var client
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let background = BackgroundTime()

    var isWaiting: Bool {
        switch phase {
        case .starting, .waiting, .code: true
        case .paired, .failed: false
        }
    }

    func start(onPaired: @escaping @MainActor (PairedDevice) -> Void) {
        stop()
        phase = .starting
        hint = nil
        // Pairing this iPhone means leaving the app for Settings.
        background.begin { [weak self] in self?.pause() }
        task = Task {
            await PairingNotice.requestPermission()
            do {
                for try await event in client.pair() {
                    handle(event, onPaired: onPaired)
                }
                try Task.checkCancellation()
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.userMessage)
            }
            background.end()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        background.end()
        PairingNotice.clear()
    }

    /// iOS is about to stop the app in the background.
    private func pause() {
        guard isWaiting, task != nil else { return }
        stop()
        phase = .failed(String(localized: """
        iOS stopped xtool in the background before pairing was done. Open the Developer Mode page \
        first, then start again here and switch straight back to it.
        """))
        PairingNotice.show(title: String(localized: "Pairing stopped"), body: String(localized: "Start again in xtool."))
    }

    private func handle(_ event: DevicePairingEvent, onPaired: @MainActor (PairedDevice) -> Void) {
        switch event {
        case .waiting(let name):
            phase = .waiting(name: name)
        case .code(let code):
            hint = nil
            phase = .code(code)
            PairingNotice.show(title: code, body: String(localized: "Type this code to pair with xtool."))
        case .failed(let message):
            hint = message
            phase = .waiting(name: DevicePairingEvent.hostName)
        case .paired(let device):
            phase = .paired(device)
            PairingNotice.show(
                title: String(localized: "Paired"),
                body: device.isThisDevice
                    ? String(localized: "xtool can now install apps on this iPhone, through LocalDevVPN.")
                    : String(localized: "xtool can now install apps on \(device.name ?? "the device").")
            )
            onPaired(device)
        }
    }
}
