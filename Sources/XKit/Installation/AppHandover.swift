import Dependencies
import Foundation
import SwiftyMobileDevice

/// What the installer leaves in an app for its first start.
public enum AppHandover: Sendable, Equatable {
    case nothing
    /// The signing certificate and the device's pairing file, but only if the app is xtool itself.
    /// For apps that the person has built from their own copy of the code.
    case toXTool
    /// What the person chose. With these an app can control the device, or sign as them.
    case chosen(certificate: Bool, pairingFile: Bool)
}

extension DependencyValues {
    private enum DevicePairingFileKey: DependencyKey {
        static let liveValue: @Sendable (_ udid: String) -> Data? = { _ in nil }
        static let testValue: @Sendable (_ udid: String) -> Data? = { _ in nil }
    }

    /// The pairing file xtool has for a device, in the form that other apps read too.
    public var devicePairingFile: @Sendable (_ udid: String) -> Data? {
        get { self[DevicePairingFileKey.self] }
        set { self[DevicePairingFileKey.self] = newValue }
    }
}

/// What an xtool that installs the xtool app leaves in it, so that both sign with one certificate (a free
/// team only has room for one) and the app can reach the device it runs on.
public struct XToolSetup: Codable, Equatable, Sendable {
    /// In the app's Info.plist, says that it reads such a file.
    static let infoKey = "XToolReadsSetup"
    static let path = "Documents/xtool-setup.plist"

    /// The device the app was installed on
    public var udid: String
    /// What that device is called: the app can't ask it before it has reached it.
    public var deviceName: String?
    public var pairingFile: Data?
    /// The team that `certificate` belongs to
    public var identityID: String?
    /// The certificate and its key, as PEM
    public var certificate: Data?

    /// Reads and deletes the file in this app's own folder, and signs with its certificate from now on.
    public static func receive() throws -> XToolSetup? {
        try receive(in: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
    }

    static func receive(in home: URL) throws -> XToolSetup? {
        @Dependency(\.signingInfoManager) var signingInfoManager
        let file = home.appendingPathComponent(path)
        guard let data = try? Data(contentsOf: file) else { return nil }
        // It has a private key: it goes away even if it can't be read.
        defer { try? FileManager.default.removeItem(at: file) }
        let setup = try PropertyListDecoder().decode(XToolSetup.self, from: data)
        if let identityID = setup.identityID, let certificate = setup.certificate {
            try signingInfoManager.setInfo(SigningInfo(file: certificate, password: nil), forIdentityID: identityID)
        }
        return setup
    }
}

/// Copies files into an app's folder on a device.
struct AppHandoverOperation {
    /// A file, and where it goes in the app's folder
    struct File: Equatable {
        var path: String
        var data: Data
    }

    @Dependency(\.signingInfoManager) private var signingInfoManager
    @Dependency(\.devicePairingFile) private var pairingFile

    let handover: AppHandover
    /// The app before it was packed
    let app: URL
    let udid: String
    /// The team that signed the app, if an Apple ID did
    let identityID: String?
    var deviceName: String?

    /// Where apps look for a pairing file, by their name. Most others use `pairingFile.plist`.
    private static let pairingPaths = [
        "SideStore": [
            "ALTPairingFile.mobiledevicepairing", "PairingFile_RemoteRP.plist", "PairingFile_Lockdown.plist",
        ],
        "LiveContainer": ["SideStore/Documents/ALTPairingFile.mobiledevicepairing"],
        "StikTest": ["stiktest_pairing.plist"],
        "ByeTunes": ["pairing file/pairingFile.plist"],
    ]

    func files() throws -> [File] {
        let infoFile = try Data(contentsOf: app.appendingPathComponent("Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: infoFile, format: nil) as? [String: Any] ?? [:]
        let isXTool = info[XToolSetup.infoKey] as? Bool == true

        let (wantsCertificate, wantsPairing) = switch handover {
        case .nothing: (false, false)
        case .toXTool: (isXTool, isXTool)
        case .chosen(let certificate, let pairingFile): (certificate, pairingFile)
        }
        let pairing = wantsPairing ? pairingFile(udid) : nil
        guard isXTool else {
            let name = (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String ?? ""
            guard let pairing else { return [] }
            return (Self.pairingPaths[name] ?? ["pairingFile.plist"]).map { File(path: "Documents/\($0)", data: pairing) }
        }

        var setup = XToolSetup(udid: udid, deviceName: deviceName, pairingFile: pairing)
        if wantsCertificate, let identityID, let info = try signingInfoManager.info(forIdentityID: identityID) {
            setup.identityID = identityID
            setup.certificate = Data(try info.pemRepresentation().utf8)
        }
        guard setup.pairingFile != nil || setup.certificate != nil else { return [] }
        return [File(path: XToolSetup.path, data: try PropertyListEncoder().encode(setup))]
    }

    func copy(_ files: [File], to bundleID: String, over connection: isolated Connection) throws {
        let client = try open(bundleID, over: connection)
        for file in files {
            var folder = URL(fileURLWithPath: "/")
            for name in file.path.split(separator: "/").dropLast() {
                folder.appendPathComponent(String(name))
                if try !client.fileExists(at: folder) { try client.createDirectory(at: folder) }
            }
            let handle = try client.open(URL(fileURLWithPath: "/" + file.path), mode: .writeOnly)
            var written = 0
            while written < file.data.count {
                written += try handle.write(file.data.dropFirst(written))
            }
        }
    }

    /// Apps signed for development share their whole folder; others at most their documents.
    private func open(_ bundleID: String, over connection: isolated Connection) throws -> AFCClient {
        do {
            return try connection.startClient(HouseArrestClient.self).vend(.container, forApp: bundleID)
        } catch {
            return try connection.startClient(HouseArrestClient.self).vend(.documents, forApp: bundleID)
        }
    }
}
