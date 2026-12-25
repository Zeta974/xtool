import Foundation
import AssetKit
import XUtils

/// Compiles one or more asset catalogs (`.xcassets`) into a single `Assets.car`, like
/// Xcode's `actool` does for a target, using the open-source AssetKit compiler so it works
/// on Linux and Android.
///
/// Supported: image sets (PNG, JPEG, HEIC, SVG, PDF; 1x/2x/3x; light/dark; sRGB/P3;
/// slices), color sets (including colors that point at a system color such as
/// systemTealColor), data sets (NSDataAsset), symbol sets (custom SF Symbols), app
/// icon sets (single-size with dark and tinted versions, or per-size; also alternate
/// icons), and `provides-namespace` folders.
/// Anything AssetKit can't compile (sprite atlases, ...) is skipped with a warning
/// instead of failing the build. So are PDF images when poppler's `pdftocairo`,
/// which draws their bitmaps, isn't installed. HEIC photos only lack a bitmap for devices older
/// than iOS 11 without libde265's `dec265`.
package struct AssetCatalogBuilder: Sendable {
    package struct Output: Sendable {
        /// Keys to merge into the bundle's Info.plist (app icon, accent color, ...).
        package var infoPlistAdditions: [String: any Sendable] = [:]
        /// Files written: loose app icon PNGs, then `Assets.car`.
        package var outputFiles: [URL] = []
    }

    package var deploymentTarget: String
    /// The devices to compile for (actool's `--target-device`); empty means iPhone and iPad.
    package var targetDevices: Set<TargetDevice>
    /// The app icon sets to compile, if any: only an app's main bundle has them. Without a
    /// name for the primary icon, it's "AppIcon" or the first one.
    package var appIcons: AppIconSelection?
    package var warn: @Sendable (String) -> Void = { stderrPrint("warning: \($0)") }

    package init(
        deploymentTarget: String,
        targetDevices: Set<TargetDevice> = [],
        appIcons: AppIconSelection?,
        warn: @escaping @Sendable (String) -> Void = { stderrPrint("warning: \($0)") }
    ) {
        self.deploymentTarget = deploymentTarget
        self.targetDevices = targetDevices
        self.appIcons = appIcons
        self.warn = warn
    }

    private static let supportedIdioms: Set<String> = ["universal", "iphone", "ipad", "ios-marketing"]
    private static let supportedImageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "svg", "pdf"]

    /// Whether `pdftocairo` (AssetKit's default PDF rasterizer) is in PATH.
    private static let hasPDFRasterizer: Bool = {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return path.split(separator: ":").contains { dir in
            FileManager.default.isExecutableFile(atPath: "\(dir)/pdftocairo")
        }
    }()

    package func compile(catalogs: [URL], into directory: URL) async throws -> Output {
        let staging = try TemporaryDirectory(name: "Assets.xcassets")
        let merged = staging.url
        try Self.writeJSON(["info": ["author": "xcode", "version": 1]], to: merged.appendingPathComponent("Contents.json"))

        var appIcons: [URL] = []
        for catalog in catalogs {
            try stage(folder: catalog, into: merged, appIcons: &appIcons, path: catalog.lastPathComponent)
        }

        var compiler = XCAssetCompiler(deploymentTarget: deploymentTarget, targetDevices: targetDevices)
        if let selection = try stageAppIcons(appIcons, into: merged) {
            compiler.appIcons = selection
        }
        let result: CompileResult
        do {
            result = try await compiler.compile(catalog: merged)
        } catch where !(error is CancellationError) {
            // Find and drop the asset(s) AssetKit can't handle, then try again.
            try await dropUncompilableSets(in: merged, compiler: compiler)
            result = try await compiler.compile(catalog: merged)
        }

        result.warnings.forEach(warn)

        var output = Output()
        if let icon = result.appIconBundle {
            for file in icon.looseFiles {
                let url = directory.appendingPathComponent(file.name)
                try file.data.write(to: url)
                output.outputFiles.append(url)
            }
            output.infoPlistAdditions.merge(icon.infoPlistAdditions) { $1 }
        }
        let car = directory.appendingPathComponent("Assets.car")
        if let carData = result.carData {
            try carData.write(to: car)
            output.outputFiles.append(car)
        } else {
            // Not one of an earlier build either.
            try? FileManager.default.removeItem(at: car)
        }
        // Xcode's ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME and
        // ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME default to these names.
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: merged.appendingPathComponent("AccentColor.colorset").path) {
            output.infoPlistAdditions["NSAccentColorName"] = "AccentColor"
        }
        if fileManager.fileExists(atPath: merged.appendingPathComponent("WidgetBackground.colorset").path) {
            output.infoPlistAdditions["NSWidgetBackgroundColorName"] = "WidgetBackground"
        }
        return output
    }

    // MARK: - Staging

    /// Copies the contents of `folder` into `destination`, keeping only what AssetKit supports.
    private func stage(folder: URL, into destination: URL, appIcons: inout [URL], path: String) throws {
        let fileManager = FileManager.default
        let children = try fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey]
        ).sorted { $0.lastPathComponent < $1.lastPathComponent }

        for child in children {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let name = child.lastPathComponent
            let childPath = "\(path)/\(name)"
            let target = destination.appendingPathComponent(name, isDirectory: true)
            switch AssetFolderKind(extension: child.pathExtension) {
            case .group:
                // A group folder; it may provide a namespace via its Contents.json.
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                let contents = child.appendingPathComponent("Contents.json")
                let targetContents = target.appendingPathComponent("Contents.json")
                if fileManager.fileExists(atPath: contents.path), !fileManager.fileExists(atPath: targetContents.path) {
                    try fileManager.copyItem(at: contents, to: targetContents)
                }
                try stage(folder: child, into: target, appIcons: &appIcons, path: childPath)
            case .imageSet where !exists(target, path: childPath):
                try stageImageSet(child, to: target, path: childPath)
            case .colorSet where !exists(target, path: childPath):
                try stageColorSet(child, to: target)
            case .dataSet where !exists(target, path: childPath):
                try stageFiles(of: "data", in: child, to: target, path: childPath)
            case .symbolSet where !exists(target, path: childPath):
                try stageFiles(of: "symbols", in: child, to: target, path: childPath)
            case .appIconSet:
                appIcons.append(child)
            case .otherPlatform, .imageSet, .colorSet, .dataSet, .symbolSet:
                break
            case .unsupported:
                warn("skipping \(childPath): .\(child.pathExtension) assets aren't supported by xtool yet")
            }
        }
    }

    private func exists(_ target: URL, path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: target.path) else { return false }
        warn("skipping \(path): an asset with the same name was already added")
        return true
    }

    private func isPresent(_ filename: String, in set: URL, path: String) -> Bool {
        if FileManager.default.fileExists(atPath: set.appendingPathComponent(filename).path) { return true }
        warn("skipping '\(filename)' of \(path): the file doesn't exist")
        return false
    }

    private func stageImageSet(_ source: URL, to target: URL, path: String) throws {
        var contents = try Self.readJSON(source.appendingPathComponent("Contents.json"))
        let images = contents["images"] as? [[String: Any]] ?? []
        var skippedFormats: Set<String> = []
        var missingPDFRasterizer = false
        let kept = images.filter { image in
            guard Self.supportedIdioms.contains(image["idiom"] as? String ?? "universal") else { return false }
            guard let filename = image["filename"] as? String else { return false }
            let ext = Self.fileExtension(of: image)
            guard Self.supportedImageExtensions.contains(ext) else {
                skippedFormats.insert(ext)
                return false
            }
            guard ext != "pdf" || Self.hasPDFRasterizer else {
                missingPDFRasterizer = true
                return false
            }
            return isPresent(filename, in: source, path: path)
        }
        if missingPDFRasterizer {
            warn("""
            skipping the PDF images of \(path): drawing them needs pdftocairo \
            (Termux: pkg install poppler; Debian/Ubuntu: apt install poppler-utils; macOS: brew install poppler)
            """)
        }
        #if !os(iOS)
        if defaultHEVCDecoder() == nil, kept.contains(where: { ["heic", "heif"].contains(Self.fileExtension(of: $0)) }) {
            warn("""
            \(path): the HEIC images work, but without the copy for old devices that Xcode adds. Making it needs dec265 \
            (Termux: pkg install libde265; Debian/Ubuntu: apt install libde265-examples; macOS: brew install libde265)
            """)
        }
        #endif
        guard !kept.isEmpty else {
            if !skippedFormats.isEmpty {
                warn("skipping \(path): .\(skippedFormats.sorted().joined(separator: "/.")) images aren't supported yet")
            }
            return
        }
        contents["images"] = kept
        try copyFiles(of: kept, from: source, to: target)
        try Self.writeJSON(contents, to: target.appendingPathComponent("Contents.json"))
    }

    /// Of an image set's entry, in lowercase.
    private static func fileExtension(of image: [String: Any]) -> String {
        URL(fileURLWithPath: image["filename"] as? String ?? "").pathExtension.lowercased()
    }

    private func stageColorSet(_ source: URL, to target: URL) throws {
        var contents = try Self.readJSON(source.appendingPathComponent("Contents.json"))
        let colors = contents["colors"] as? [[String: Any]] ?? []
        contents["colors"] = colors.filter { Self.supportedIdioms.contains($0["idiom"] as? String ?? "universal") }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Self.writeJSON(contents, to: target.appendingPathComponent("Contents.json"))
    }

    /// A data or symbol set: its entries for iOS devices, with their files.
    private func stageFiles(of key: String, in source: URL, to target: URL, path: String) throws {
        var contents = try Self.readJSON(source.appendingPathComponent("Contents.json"))
        let entries = contents[key] as? [[String: Any]] ?? []
        let kept = entries.filter { entry in
            guard let filename = entry["filename"] as? String,
                  Self.supportedIdioms.contains(entry["idiom"] as? String ?? "universal") else { return false }
            return isPresent(filename, in: source, path: path)
        }
        guard !kept.isEmpty else { return }
        contents[key] = kept
        try copyFiles(of: kept, from: source, to: target)
        try Self.writeJSON(contents, to: target.appendingPathComponent("Contents.json"))
    }

    /// Copies the primary and the alternate app icons, and returns them with the primary one named.
    private func stageAppIcons(_ icons: [URL], into merged: URL) throws -> AppIconSelection? {
        guard var selection = appIcons, let primary = Self.pickAppIcon(icons, named: selection.primary) else { return nil }
        func name(_ icon: URL) -> String { icon.deletingPathExtension().lastPathComponent }
        let wasNamed = selection.primary != nil
        selection.primary = name(primary)
        let alternates = icons.filter { selection.isAlternate(name($0)) }
        let ignored = icons.filter { $0 != primary && !alternates.contains($0) }
        // Like Xcode, say nothing if the project names its icons.
        if !wasNamed, !ignored.isEmpty {
            warn("""
            using app icon '\(name(primary))'; ignoring other app icon sets \
            (\(ignored.map(\.lastPathComponent).joined(separator: ", ")))
            """)
        }
        for icon in [primary] + alternates where !exists(
            merged.appendingPathComponent(icon.lastPathComponent, isDirectory: true),
            path: icon.lastPathComponent
        ) {
            try stageAppIcon(icon, into: merged)
        }
        return selection
    }

    private func stageAppIcon(_ source: URL, into merged: URL) throws {
        var contents = try Self.readJSON(source.appendingPathComponent("Contents.json"))
        let images = contents["images"] as? [[String: Any]] ?? []
        // Keep the iOS entries that have an image (Xcode templates leave empty slots).
        let kept = images.filter { image in
            guard let filename = image["filename"] as? String else { return false }
            // A missing dark or tinted version is no reason to go without the icon.
            guard image["appearances"] == nil || isPresent(filename, in: source, path: source.lastPathComponent) else {
                return false
            }
            if let platform = image["platform"] as? String, platform != "ios" { return false }
            return Self.supportedIdioms.contains(image["idiom"] as? String ?? "universal")
        }
        guard !kept.isEmpty else {
            warn("skipping app icon \(source.lastPathComponent): it has no iOS images")
            return
        }
        contents["images"] = kept
        let target = merged.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        try copyFiles(of: kept, from: source, to: target)
        try Self.writeJSON(contents, to: target.appendingPathComponent("Contents.json"))
    }

    private func copyFiles(of entries: [[String: Any]], from source: URL, to target: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        for filename in Set(entries.compactMap { $0["filename"] as? String }) {
            let destination = target.appendingPathComponent(filename)
            guard !fileManager.fileExists(atPath: destination.path) else { continue }
            try fileManager.copyItem(at: source.appendingPathComponent(filename), to: destination)
        }
    }

    package static func pickAppIcon(_ icons: [URL], named name: String? = nil) -> URL? {
        icons.first { $0.deletingPathExtension().lastPathComponent == (name ?? "AppIcon") }
            ?? icons.min { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: - Fallback

    /// Compiles every asset on its own and removes the ones that fail, with a warning.
    private func dropUncompilableSets(in merged: URL, compiler: XCAssetCompiler) async throws {
        var compiler = compiler
        // Each app icon set is the only one of its catalog here.
        compiler.appIcons = AppIconSelection()
        for set in Self.assetSets(in: merged) {
            let probe = try TemporaryDirectory(name: "Probe.xcassets")
            try FileManager.default.copyItem(
                at: set,
                to: probe.url.appendingPathComponent(set.lastPathComponent, isDirectory: true)
            )
            do {
                _ = try await compiler.compile(catalog: probe.url)
            } catch where !(error is CancellationError) {
                let name = set.path.dropFirst(merged.path.count + 1)
                warn("skipping asset \(name): \(error)")
                try FileManager.default.removeItem(at: set)
            }
        }
    }

    private static func assetSets(in folder: URL) -> [URL] {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        return children.sorted { $0.path < $1.path }.flatMap { child -> [URL] in
            switch AssetFolderKind(extension: child.pathExtension) {
            case .imageSet, .colorSet, .appIconSet, .dataSet, .symbolSet: [child]
            case .group: (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                ? assetSets(in: child) : []
            case .unsupported, .otherPlatform: []
            }
        }
    }

    // MARK: - JSON

    private static func readJSON(_ url: URL) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        guard let dict = object as? [String: Any] else {
            throw StringError("\(url.path): expected a JSON object")
        }
        return dict
    }

    private static func writeJSON(_ object: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: url)
    }
}
