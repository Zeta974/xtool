import CryptoKit
import Foundation
#if canImport(XcodeSDK) && canImport(XKit)
import XcodeSDK
import XKit
#endif

/// Apple's Metal compiler on this iPhone, which compiles shaders like the Xcode that it belongs to.
///
/// Like Xcode, the app downloads it from Apple when it's needed. The XMetal framework runs it (iOS/MetalEngine).
struct MetalCompiler: Hashable, Sendable, Identifiable {
    /// Apple's build number of the toolchain
    var build: String
    var size: Int

    var id: String { build }
    var folder: URL { Self.folder.appendingPathComponent(build, isDirectory: true) }
    /// The path of `metal`
    var program: URL { folder.appendingPathComponent("bin/metal") }

    /// Has a folder for each toolchain, named after its build.
    private static let folder = URL.applicationSupportDirectory.appendingPathComponent("Metal", isDirectory: true)
    /// What a toolchain's folder is called until it's complete
    private static let newName = "new"

    enum Progress: Hashable, Sendable {
        case preparing
        case downloading(received: Int64, total: Int64)
        case unpacking(Double)

        var text: String {
            switch self {
            case .preparing: String(localized: "Asking Apple for the Metal compiler…")
            case .downloading(let received, let total):
                String(localized: "Downloading: \(Int(received).byteCount) of \(Int(total).byteCount)")
            case .unpacking(let done):
                String(localized: "Unpacking: \(done.formatted(.percent.precision(.fractionLength(0))))")
            }
        }

        /// Of everything
        var fraction: Double {
            switch self {
            case .preparing: 0
            case .downloading(let received, let total): Double(received) / Double(max(total, 1)) * 0.8
            case .unpacking(let done): 0.8 + done * 0.2
            }
        }
    }

    // MARK: - What's here

    @concurrent
    static func installed() async -> [MetalCompiler] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap(find).sorted { $0.build.compare($1.build, options: .numeric) == .orderedDescending }
    }

    private static func find(_ build: String) -> MetalCompiler? {
        let found = MetalCompiler(build: build, size: 0)
        guard build != newName, FileManager.default.fileExists(atPath: found.program.path) else { return nil }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        let files = FileManager.default.enumerator(at: found.folder, includingPropertiesForKeys: Array(keys))
        var size = 0
        while let file = files?.nextObject() as? URL {
            size += (try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0
        }
        return MetalCompiler(build: build, size: size)
    }

    /// The compiler that belongs to an SDK's Xcode, if it's here
    static func installed(for sdk: InstalledSDK) -> MetalCompiler? {
        xcodeBuild(of: sdk).flatMap { knownBuilds[$0] }.flatMap(find)
    }

    /// The toolchain's build for each Xcode build that was looked up
    private static var knownBuilds: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "metal.builds") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "metal.builds") }
    }

    /// Such as `17C529`
    private static func xcodeBuild(of sdk: InstalledSDK) -> String? {
        let info = sdk.bundle.appendingPathComponent("xcode-info.plist")
        guard let data = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist["DTXcodeBuild"] as? String
    }

    func remove() throws { try FileManager.default.removeItem(at: folder) }

    /// Whether a folder has shaders that Xcode would compile.
    static func isNeeded(for source: URL) -> Bool {
        let files = FileManager.default.enumerator(
            at: source, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        while let file = files?.nextObject() as? URL {
            if file.pathExtension == "metal" { return true }
        }
        return false
    }
}

#if canImport(XcodeSDK) && canImport(XKit)
extension MetalCompiler {
    static let isAvailable = FileManager.default.fileExists(atPath: BuildLibrary.file("XMetal").path)

    // MARK: - Download

    /// Gets the compiler that belongs to an SDK's Xcode from Apple, unless it's here.
    @concurrent
    static func install(
        for sdk: InstalledSDK, progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> MetalCompiler {
        if let compiler = installed(for: sdk) { return compiler }
        guard let xcodeBuild = xcodeBuild(of: sdk) else {
            throw BuildLibrary.Failure(errorDescription: String(localized: """
            This SDK doesn't say which Xcode it's from, so its Metal compiler isn't known. Get the SDK again.
            """))
        }
        progress(.preparing)
        let asset = try await findAsset(xcodeBuild: xcodeBuild)
        if let compiler = find(asset.build) {
            knownBuilds[xcodeBuild] = asset.build
            return compiler
        }

        let files = FileManager.default
        try prepareFolder()
        let new = folder.appendingPathComponent(newName, isDirectory: true)
        try? files.removeItem(at: new)
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: new) }
        let archive = new.appendingPathComponent("toolchain.aar")
        try await download(asset, to: archive, progress: progress)

        // Most of the time goes into the first part, which decrypts everything.
        progress(.unpacking(0))
        let image = new.appendingPathComponent("toolchain.dmg")
        try MetalToolchainArchive.extractImage(
            from: archive, key: asset.key, to: image, decompressor: .system
        ) {
            progress(.unpacking($0 * 0.6))
        }
        try files.removeItem(at: archive)
        let toolchain = new.appendingPathComponent("toolchain", isDirectory: true)
        try DeviceMetalToolchain.install(image: image, folder: toolchain, decompressor: .system) {
            progress(.unpacking(0.6 + $0 * 0.4))
        }
        let result = MetalCompiler(build: asset.build, size: 0)
        try? files.removeItem(at: result.folder)
        try files.moveItem(at: toolchain, to: result.folder)
        knownBuilds[xcodeBuild] = asset.build
        guard let compiler = find(asset.build) else { throw CocoaError(.fileReadNoSuchFile) }
        return compiler
    }

    /// Not part of the iPhone's backups: Apple has everything in it.
    private static func prepareFolder() throws {
        var folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    private static func findAsset(xcodeBuild: String) async throws -> MetalToolchainCatalog.Asset {
        let index = try await get(URLRequest(url: MetalToolchainCatalog.index))
        for build in try MetalToolchainCatalog.builds(forXcode: xcodeBuild, index: index) {
            let answer = try await get(MetalToolchainCatalog.request(forBuild: build))
            if let asset = try MetalToolchainCatalog.asset(build: build, answer: answer) { return asset }
        }
        throw BuildLibrary.Failure(
            errorDescription: String(localized: "Apple has no Metal compiler for this Xcode (\(xcodeBuild)).")
        )
    }

    private static func get(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        return data
    }

    private static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard 200..<300 ~= status else { throw BackgroundDownload.Refused(status: status) }
    }

    private static func download(
        _ asset: MetalToolchainCatalog.Asset, to file: URL, progress: @escaping @Sendable (Progress) -> Void
    ) async throws {
        // What a stopped download needs to go on
        let resume = folder.appendingPathComponent("\(asset.build).resume")
        let observer = DownloadObserver { received in
            progress(.downloading(received: received, total: asset.downloadSize))
        }
        let downloaded: (URL, URLResponse)
        do {
            if let data = try? Data(contentsOf: resume) {
                try? FileManager.default.removeItem(at: resume)
                downloaded = try await URLSession.shared.download(resumeFrom: data, delegate: observer)
            } else {
                downloaded = try await URLSession.shared.download(from: asset.url, delegate: observer)
            }
        } catch {
            if let data = (error as? URLError)?.downloadTaskResumeData { try? data.write(to: resume) }
            throw error
        }
        defer { try? FileManager.default.removeItem(at: downloaded.0) }
        try check(downloaded.1)
        let digest = SHA256.hash(data: try Data(contentsOf: downloaded.0, options: .mappedIfSafe))
        guard Data(digest) == asset.checksum else {
            throw BuildLibrary.Failure(
                errorDescription: String(localized: "The downloaded Metal compiler is damaged. Try again.")
            )
        }
        try FileManager.default.moveItem(at: downloaded.0, to: file)
    }

    private final class DownloadObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let progress: @Sendable (Int64) -> Void
        private var observation: NSKeyValueObservation?

        init(progress: @escaping @Sendable (Int64) -> Void) { self.progress = progress }

        // The only call before the task ends, so nothing else uses `observation`.
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.observe(\.countOfBytesReceived) { [progress] task, _ in
                progress(task.countOfBytesReceived)
            }
        }
    }

    // MARK: - Use

    /// iOS only loads code that is signed like this app. Once for each installation of xtool is enough,
    /// whose certificate may be a new one.
    @concurrent
    func sign(certificates: [Data]) async throws {
        guard let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let current = try? Data(contentsOf: profile) else { throw RunningAppSigner.Error.noProfile }
        let signedFor = folder.appendingPathComponent("signed-for.mobileprovision")
        guard (try? Data(contentsOf: signedFor)) != current else { return }
        let signer = try RunningAppSigner(certificates: certificates)
        for name in DeviceMetalToolchain.programs {
            try signer.sign(library: folder.appendingPathComponent("bin/\(name)"))
        }
        try current.write(to: signedFor, options: .atomic)
    }
}
#else
extension MetalCompiler {
    static let isAvailable = false

    static func install(
        for sdk: InstalledSDK, progress: @escaping @Sendable (Progress) -> Void
    ) async throws -> MetalCompiler { throw SigningUnavailable() }
}
#endif
