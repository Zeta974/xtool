#if canImport(Android)
import Android
#endif
import Foundation
import SwiftyMobileDevice
import ConcurrencyExtras
import Dependencies
import XUtils

extension LockdownClient {
    static let installerLabel = "xtool"
}

public protocol IntegratedInstallerDelegate: AnyObject, Sendable {
    func setPresentedMessage(_ message: IntegratedInstaller.Message?)
    func installerDidUpdate(toStage stage: String, progress: Double?)

    // defaults to always returning true
    func confirmRevocation(of certificates: [DeveloperServicesCertificate]) async -> Bool

    /// Something that didn't stop the install, but that the person should know
    func installerDidNote(_ note: IntegratedInstaller.Note)
}

extension IntegratedInstallerDelegate {
    public func confirmRevocation(of certificates: [DeveloperServicesCertificate]) async -> Bool {
        true
    }

    public func installerDidNote(_ note: IntegratedInstaller.Note) {}
}

public actor IntegratedInstaller {

    public enum Error: LocalizedError {
        case alreadyInstalling
        case deviceInfoFetchFailed
        case noTeamFound
        case appExtractionFailed
        case appCorrupted
        case appPackagingFailed
        case pairingFailed

        public var errorDescription: String? {
            "Installer.Error.\(self)"
        }
    }

    public enum Message {
        case pairDevice
        case unlockDevice
    }

    public enum Note: Sendable {
        /// The app is signed without these entitlements, because the provisioning profiles don't have them.
        case leftOut(entitlements: [String])
        case handedOver
        /// The app is installed, but it didn't get the files it was meant to.
        case handoverFailed(any Swift.Error)
        case nothingToHandOver
        /// The app that's about to be installed takes the place of this one, so iOS may end this one any time.
        case replacesThisApp
        /// The device has the whole app and is installing it. Comes again with each step, named as the device does.
        case deviceStatus(String)
    }

    /// Who signs the apps
    public enum Identity: Sendable {
        case developerServices(DeveloperAPIAuthData)
        case profiles(ProfileIdentity)
    }

    let identity: Identity
    public weak var delegate: IntegratedInstallerDelegate?

    @Dependency(\.zipCompressor) private var compressor

    private var appInstaller: AppInstaller?

    private var stage: String?

    private nonisolated let updateTask = LockIsolated<Task<Void, Never>?>(nil)

    private nonisolated func queueUpdateTask(
        _ perform: @escaping @Sendable (isolated IntegratedInstaller) async -> Void
    ) {
        updateTask.withValue { task in
            task = Task { [prev = task] in
                await prev?.value
                await perform(self)
            }
        }
    }

    private func updateStage(
        to stage: String,
        initialProgress: Double? = 0
    ) async throws {
        await Task.yield()
        try Task.checkCancellation()
        updateStageIgnoringCancellation(to: stage, initialProgress: initialProgress)
    }

    private func updateStageIgnoringCancellation(
        to stage: String,
        initialProgress: Double? = 0
    ) {
        guard self.stage != stage else { return }
        self.stage = stage
        delegate?.installerDidUpdate(toStage: stage, progress: initialProgress)
    }

    private func updateProgress(to progress: Double?) async throws {
        await Task.yield()
        try Task.checkCancellation()
        updateProgressIgnoringCancellation(to: progress)
    }

    private func updateProgressIgnoringCancellation(to progress: Double?) {
        guard let stage = stage else {
            preconditionFailure("Cannot change progress without setting stage at least once")
        }
        delegate?.installerDidUpdate(toStage: stage, progress: progress)
    }

    public init(
        auth: DeveloperAPIAuthData,
        delegate: IntegratedInstallerDelegate
    ) {
        self.init(identity: .developerServices(auth), delegate: delegate)
    }

    public init(
        identity: Identity,
        delegate: IntegratedInstallerDelegate
    ) {
        self.identity = identity
        self.delegate = delegate
    }

    private func performWithRecovery<T>(
        repeatAfter: TimeInterval = 0.1,
        block: () async throws -> sending T
    ) async throws -> sending T {
        var currMessage: Message?

        defer {
            if currMessage != nil {
                delegate?.setPresentedMessage(nil)
            }
        }

        while true {
            let nextMessage: Message
            do {
                return try await block()
            } catch let error as LockdownClient.Error where error == .pairingDialogResponsePending {
                nextMessage = .pairDevice
            } catch let error as LockdownClient.Error where error == .passwordProtected {
                nextMessage = .unlockDevice
            }
            if currMessage != nextMessage {
                delegate?.setPresentedMessage(nextMessage)
                currMessage = nextMessage
            }
            try await Task.sleep(seconds: repeatAfter)
        }
    }

    private func fetchPairingKeys(with lockdownClient: LockdownClient, udid: String) async throws -> Data {
        try lockdownClient.setValue(udid, forDomain: "com.apple.mobile.wireless_lockdown", key: "WirelessBuddyID")
        try lockdownClient.setValue(true, forDomain: "com.apple.mobile.wireless_lockdown", key: "EnableWifiConnections")

        try await updateProgress(to: 2/3)

        // see WirelessPairRecord for why the HostID and SystemBUID are replaced
        let record: WirelessPairRecord
        do {
            record = try WirelessPairRecord.derive(from: USBMux.pairRecord(forUDID: udid), udid: udid)
        } catch is WirelessPairRecord.Error {
            throw Error.pairingFailed
        }
        try await performWithRecovery {
            try lockdownClient.pair(withRecord: record.lockdownRecord)
        }

        try await updateProgress(to: 1)

        return record.fileData
    }

    @discardableResult
    public func install(
        app: URL,
        udid: String,
        lookupMode: LookupMode,
        configureDevice: Bool,
        handover: AppHandover = .nothing,
        onThisDevice: Bool = false
    ) async throws -> String {
        try await self.updateStage(to: "Unpacking app", initialProgress: nil)

        let _tempDir = try TemporaryDirectory(name: "staging")
        let tempDir = _tempDir.url
        defer { withExtendedLifetime(_tempDir) {} }

        switch app.pathExtension {
        case "ipa":
            try await compressor.decompress(
                file: app,
                in: tempDir,
                progress: { progress in
                    self.queueUpdateTask {
                        $0.updateProgressIgnoringCancellation(to: progress)
                    }
                }
            )
        case "app":
            let payload = tempDir.appendingPathComponent("Payload")
            let dest = payload.appendingPathComponent(app.lastPathComponent)
            try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: app, to: dest)
        default:
            throw Error.appExtractionFailed
        }

        try await self.updateProgress(to: 1)

        let payload = tempDir.appendingPathComponent("Payload")
        guard let appDir = payload.implicitContents.first(where: { $0.pathExtension == "app" })
            else { throw Error.appExtractionFailed }

        try await updateStage(to: "Preparing device")

        // TODO: Maybe use `Connection` here instead of creating the lockdown
        // client manually?
        let device = try Device(udid: udid, lookupMode: lookupMode)

        try await updateProgress(to: configureDevice ? 1/3 : 1/2)

        // we can't reuse any previously created client because we need to perform a handshake this time
        let lockdownClient = try await performWithRecovery {
            try LockdownClient(
                device: device,
                label: LockdownClient.installerLabel,
                performHandshake: true
            )
        }

        let deviceName = try lockdownClient.deviceName()

        let pairingKeys: Data? = if configureDevice {
            try await fetchPairingKeys(with: lockdownClient, udid: udid)
        } else {
            nil
        }
        _ = pairingKeys

        try await updateProgress(to: 1)

        let bundleID = try await signInPlace(
            app: appDir,
            targetDevice: .init(udid: udid, name: deviceName),
        )

        let replacesThisApp = onThisDevice && bundleID == Bundle.main.bundleIdentifier
        if replacesThisApp { queueUpdateTask { $0.delegate?.installerDidNote(.replacesThisApp) } }

        let appInstaller = AppInstaller(
            ipa: { try await self.package(payload) },
            // The device has to go on after this app ended. That's known to work once it has the whole
            // .ipa, as AltStore and SideStore do it.
            appDirectory: replacesThisApp ? nil : appDir,
            udid: udid,
            connectionPreferences: .init(lookupMode: lookupMode)
        )
        self.appInstaller = appInstaller
        do {
            try await StepTimer.measure("Send to the device and install") {
                try await appInstaller.install(
                    progress: { stage in
                        self.queueUpdateTask {
                            $0.updateStageIgnoringCancellation(to: stage.displayName)
                            $0.updateProgressIgnoringCancellation(to: stage.displayProgress)
                            if case .installing(let status, _) = stage {
                                $0.delegate?.installerDidNote(.deviceStatus(status))
                            }
                        }
                    }
                )
            }
        } catch {
            // The device may have refused the profile, so get a new one next time.
            ProvisioningCache().removeAll()
            throw error
        }
        // It keeps this app's data, so it has everything.
        guard !replacesThisApp else { return bundleID }
        try await self.handOver(
            handover, app: appDir, bundleID: bundleID, udid: udid, preferences: .init(lookupMode: lookupMode)
        )
        return bundleID
    }

    private func package(_ payload: URL) async throws -> URL {
        try await updateStage(to: "Packaging", initialProgress: nil)
        let ipa = try await StepTimer.measure("Package the .ipa") {
            try await compressor.compress(
                directory: payload,
                progress: { progress in
                    self.queueUpdateTask {
                        $0.updateProgressIgnoringCancellation(to: progress)
                    }
                }
            )
        }
        try await updateProgress(to: 1)
        return ipa
    }

    private func handOver(
        _ handover: AppHandover, app: URL, bundleID: String, udid: String, preferences: Connection.Preferences
    ) async throws {
        guard handover != .nothing else { return }
        let identityID: String? = if case .developerServices(let auth) = identity { auth.identityID } else { nil }
        var operation = AppHandoverOperation(handover: handover, app: app, udid: udid, identityID: identityID)
        let note: Note
        do {
            if try operation.files().isEmpty {
                // Nothing was asked for if it's about xtool only and this isn't.
                guard handover != .toXTool else { return }
                note = .nothingToHandOver
            } else {
                try await updateStage(to: "Setting up the app", initialProgress: nil)
                let connection = try await Connection.connection(forUDID: udid, preferences: preferences) { _ in }
                operation.deviceName = try? connection.client.deviceName()
                try await operation.copy(operation.files(), to: bundleID, over: connection)
                note = .handedOver
            }
        } catch let error as CancellationError {
            throw error
        } catch {
            note = .handoverFailed(error)
        }
        queueUpdateTask { $0.delegate?.installerDidNote(note) }
    }

    @discardableResult
    public func signInPlace(
        app: URL,
        targetDevice: SigningContext.TargetDevice? = nil,
    ) async throws -> String {
        let signer: AutoSigner
        switch identity {
        case .developerServices(let auth):
            let context = SigningContext(
                auth: auth,
                targetDevice: targetDevice,
            )
            signer = AutoSigner(context: context) { certs in
                await self.delegate?.confirmRevocation(of: certs) ?? false
            }
        case .profiles(let profiles):
            signer = AutoSigner(identity: profiles, udid: targetDevice?.udid) { entitlements in
                self.queueUpdateTask { $0.delegate?.installerDidNote(.leftOut(entitlements: entitlements)) }
            }
        }

        return try await signer.sign(
            app: app,
            status: { @Sendable status in
                self.queueUpdateTask {
                    $0.updateStageIgnoringCancellation(to: status)
                }
            },
            progress: { progress in
                self.queueUpdateTask {
                    $0.updateProgressIgnoringCancellation(to: progress)
                }
            },
            didProvision: { @Sendable [self] in
                // TODO: reintroduce Superconfig
                _ = self
            }
        )
    }

}
