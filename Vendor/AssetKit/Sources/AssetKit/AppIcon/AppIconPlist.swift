import Foundation

struct AppIconPlistResult: Sendable {
    var infoPlistAdditions: [String: any Sendable]
    var iconName: String
    /// The icons compiled into the car.
    var iconFiles: [IconFile]
    /// The PNGs copied next to the car, when they aren't `iconFiles` themselves.
    var looseFiles: [LooseFile]?
    /// For a single-size icon: the sizes of its multi-sized image rendition.
    var multiSizes: [MultiSizedBody.Size] = []
    /// For a single-size icon: the devices it is compiled for, each with its own copy in the car.
    var multiSizeIdioms: [Idiom] = []
    /// Dark or tinted versions that had to be left out.
    var warnings: [String] = []
}

struct IconFile: Sendable, Hashable {
    var idiom: Idiom
    var pointSize: Double
    var scale: Int
    /// Name of the file the pixels came from, or the name actool would give a generated one.
    var sourceName: String
    var image: PNGResizer.Bitmap
    var outputName: String
    /// The key's icon index, when not the one of `pointSize`.
    var iconIndex: UInt16?
    /// The key's appearance: 0, or the one of a dark or tinted version.
    var appearance: UInt16 = 0
}

enum AppIconPlistEmitter {
    /// `targetDevices` is actool's `--target-device`; empty means iPhone and iPad.
    static func emit(
        _ appIcon: LoadedAppIcon,
        targetDevices: Set<TargetDevice> = [],
        standaloneIcons: AppIconSelection.StandaloneIcons = .default
    ) throws -> AppIconPlistResult {
        if let master = try singleSizeMaster(of: appIcon) {
            return try singleSize(
                appIcon, master: master, targetDevices: targetDevices, standaloneIcons: standaloneIcons
            )
        }
        var iphoneFiles: [String] = []
        var ipadFiles: [String] = []
        var allFiles: [IconFile] = []

        let entries = try iconEntries(for: appIcon)
        for entry in entries {
            let bundleName = "\(appIcon.name)\(formatSize(entry.pointSize))x\(formatSize(entry.pointSize))"
            allFiles.append(IconFile(
                idiom: entry.idiom,
                pointSize: entry.pointSize,
                scale: entry.scale,
                sourceName: entry.sourceName,
                image: entry.image,
                outputName: bundleName
            ))
            switch entry.idiom {
            case .iphone:
                if !iphoneFiles.contains(bundleName) { iphoneFiles.append(bundleName) }
            case .ipad:
                if !ipadFiles.contains(bundleName) { ipadFiles.append(bundleName) }
            default:
                break
            }
        }

        var bundleIcons: [String: any Sendable] = [
            "CFBundleIconName": appIcon.name,
        ]
        if !iphoneFiles.isEmpty {
            bundleIcons["CFBundlePrimaryIcon"] = [
                "CFBundleIconName": appIcon.name,
                "CFBundleIconFiles": iphoneFiles,
            ] as [String: any Sendable]
        }

        var additions: [String: any Sendable] = [
            "CFBundleIcons": bundleIcons,
            "CFBundleIconName": appIcon.name,
        ]

        if !ipadFiles.isEmpty {
            additions["CFBundleIcons~ipad"] = [
                "CFBundleIconName": appIcon.name,
                "CFBundlePrimaryIcon": [
                    "CFBundleIconName": appIcon.name,
                    "CFBundleIconFiles": ipadFiles,
                ] as [String: any Sendable],
            ] as [String: any Sendable]
        }

        let fallback = Array(Set(iphoneFiles + ipadFiles)).sorted()
        if !fallback.isEmpty {
            additions["CFBundleIconFiles"] = fallback
        }

        return AppIconPlistResult(
            infoPlistAdditions: additions,
            iconName: appIcon.name,
            iconFiles: allFiles
        )
    }

    /// Adds the alternate icons to `additions`, as actool lists them: by name only, their
    /// images are read from the car.
    static func addAlternates(_ names: [String], to additions: inout [String: any Sendable]) {
        guard !names.isEmpty else { return }
        let alternates = Dictionary(uniqueKeysWithValues: names.map { name in
            (name, ["CFBundleIconName": name] as [String: any Sendable])
        })
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            var icons = additions[key] as? [String: any Sendable] ?? [:]
            icons["CFBundleAlternateIcons"] = alternates
            additions[key] = icons
        }
    }

    /// The master of a single-size icon: the only default-appearance entry is
    /// one universal 1024x1024 image.
    private static func singleSizeMaster(of appIcon: LoadedAppIcon) throws -> (filename: String, image: PNGResizer.Bitmap)? {
        let defaults = appIcon.contents.images.filter { ($0.appearances ?? []).isEmpty }
        guard defaults.count == 1, let image = defaults.first, image.isSingleSizeMaster,
              image.platform == nil || image.platform == "ios",
              let filename = image.filename, !filename.isEmpty else { return nil }
        let src = appIcon.directory.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: src.path) else {
            throw XCAssetCompilerError.missingReferencedFile(asset: appIcon.name, filename: filename)
        }
        return (filename, try decode(Data(contentsOf: src), filename: filename, appIcon: appIcon))
    }

    /// A single-size icon as actool (Xcode 26.3 Convoy, Xcode 26.6 AppIconProbe) compiles it:
    /// for each target device the master alone in the car (scale 1, icon index 1) plus a
    /// multi-sized image rendition listing it, two loose PNGs (60pt @2x for iPhone, 76pt
    /// @2x for iPad, even in an iPhone-only app) and no top-level icon keys in Info.plist.
    /// Dark and tinted versions (Xcode 26.6 IconVariantsProbe) are more images in the car,
    /// whatever the deployment target; the multi-sized rendition doesn't mention them.
    private static func singleSize(
        _ appIcon: LoadedAppIcon,
        master: (filename: String, image: PNGResizer.Bitmap),
        targetDevices: Set<TargetDevice>,
        standaloneIcons: AppIconSelection.StandaloneIcons
    ) throws -> AppIconPlistResult {
        let decoded = master.image
        guard decoded.width == 1024, decoded.height == 1024 else {
            throw XCAssetCompilerError.appIconSourceSizeMismatch(
                asset: appIcon.name,
                filename: master.filename,
                expected: "1024x1024",
                actual: "\(decoded.width)x\(decoded.height)"
            )
        }
        let name = appIcon.name
        let idioms = [Idiom.iphone, .ipad].filter { idiom in
            targetDevices.isEmpty || targetDevices.contains { $0.rawValue == idiom.rawValue }
        }
        let (variants, warnings) = singleSizeVariants(of: appIcon)
        let images = [(appearance: AppearanceKeys.any, filename: master.filename, image: decoded)] + variants
        let icons = idioms.flatMap { idiom in
            images.map { image in
                IconFile(
                    idiom: idiom, pointSize: 1024, scale: 1, sourceName: image.filename,
                    image: image.image, outputName: name, iconIndex: 1, appearance: image.appearance
                )
            }
        }
        func scaled(_ pixels: Int) -> Data {
            AppleIconPNG.encode(PNGResizer.resize(decoded, width: pixels, height: pixels))
        }
        let loose = standaloneIcons == .none ? [] : [
            LooseFile(name: "\(name)60x60@2x.png", data: scaled(120)),
            LooseFile(name: "\(name)76x76@2x~ipad.png", data: scaled(152)),
        ]
        var store: [LooseFile] = []
        var phoneIcon: [String: any Sendable] = ["CFBundleIconName": name]
        var padIcon: [String: any Sendable] = [:]
        switch standaloneIcons {
        case .default:
            phoneIcon["CFBundleIconFiles"] = ["\(name)60x60"]
            padIcon["CFBundleIconFiles"] = ["\(name)60x60", "\(name)76x76"]
        case .none:
            break
        case .all:
            store = [LooseFile(name: "\(name)1024x1024.png", data: AppleIconPNG.encode(decoded))]
            phoneIcon["CFBundleIconFiles"] = ["\(name)1024x1024", "\(name)60x60"]
            padIcon["CFBundleIconFiles"] = ["\(name)1024x1024", "\(name)76x76"]
        }
        // Only an app that runs on iPad gets the icon's name here.
        if idioms.contains(.ipad) { padIcon["CFBundleIconName"] = name }
        let additions: [String: any Sendable] = [
            "CFBundleIcons": ["CFBundlePrimaryIcon": phoneIcon] as [String: any Sendable],
            "CFBundleIcons~ipad": ["CFBundlePrimaryIcon": padIcon] as [String: any Sendable],
        ]
        return AppIconPlistResult(
            infoPlistAdditions: additions,
            iconName: name,
            iconFiles: icons,
            looseFiles: store + loose,
            multiSizes: [.init(width: 1024, height: 1024, index: 1)],
            multiSizeIdioms: idioms,
            warnings: warnings
        )
    }

    /// The dark and tinted versions of a single-size icon. One that can't be used is left
    /// out with a warning: the app still has its default icon.
    private static func singleSizeVariants(
        of appIcon: LoadedAppIcon
    ) -> (variants: [(appearance: UInt16, filename: String, image: PNGResizer.Bitmap)], warnings: [String]) {
        var variants: [(appearance: UInt16, filename: String, image: PNGResizer.Bitmap)] = []
        var warnings: [String] = []
        for image in appIcon.contents.images where image.isSingleSizeMaster {
            let appearance = Appearance.keyValue(image.appearances)
            guard appearance != AppearanceKeys.any, let filename = image.filename, !filename.isEmpty,
                  image.platform == nil || image.platform == "ios",
                  !variants.contains(where: { $0.appearance == appearance }) else { continue }
            do {
                let source = try Data(contentsOf: appIcon.directory.appendingPathComponent(filename))
                let decoded = try decode(source, filename: filename, appIcon: appIcon)
                guard decoded.width == 1024, decoded.height == 1024 else {
                    throw XCAssetCompilerError.appIconSourceSizeMismatch(
                        asset: appIcon.name,
                        filename: filename,
                        expected: "1024x1024",
                        actual: "\(decoded.width)x\(decoded.height)"
                    )
                }
                variants.append((appearance, filename, decoded))
            } catch {
                warnings.append("skipping '\(filename)' of app icon '\(appIcon.name)': \(error)")
            }
        }
        return (variants, warnings)
    }

    private static func decode(_ data: Data, filename: String, appIcon: LoadedAppIcon) throws -> PNGResizer.Bitmap {
        guard SourceFormat.detect(filename: filename) == .png else {
            throw XCAssetCompilerError.unsupportedAppIconSource(asset: appIcon.name, filename: filename)
        }
        return try PNGResizer.decode(data)
    }

    private struct Entry {
        var idiom: Idiom
        var pointSize: Double
        var scale: Int
        var sourceName: String
        var image: PNGResizer.Bitmap
    }

    /// The icons to emit: one per `Contents.json` entry, or, for the single-size
    /// format, the sizes generated from the 1024x1024 master.
    private static func iconEntries(for appIcon: LoadedAppIcon) throws -> [Entry] {
        var entries: [Entry] = []
        for image in appIcon.contents.images {
            if let platform = image.platform, platform != "ios" {
                throw XCAssetCompilerError.unsupportedAppIconPlatform(asset: appIcon.name, platform: platform)
            }
            // Only single-size icons can have dark and tinted versions.
            if !(image.appearances ?? []).isEmpty { continue }

            guard let filename = image.filename, !filename.isEmpty else {
                throw XCAssetCompilerError.appIconSizeMissing(asset: appIcon.name, size: image.size)
            }
            let src = appIcon.directory.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: src.path) else {
                throw XCAssetCompilerError.missingReferencedFile(asset: appIcon.name, filename: filename)
            }
            let bitmap = try decode(Data(contentsOf: src), filename: filename, appIcon: appIcon)

            if image.isSingleSizeMaster {
                entries.append(contentsOf: try expandMaster(bitmap, filename: filename, appIcon: appIcon))
                continue
            }
            guard let (w, _) = image.pointSize, let scale = image.scale?.factor else {
                throw XCAssetCompilerError.appIconSizeMissing(asset: appIcon.name, size: image.size)
            }
            entries.append(Entry(idiom: image.idiom, pointSize: w, scale: scale, sourceName: filename, image: bitmap))
        }
        return entries
    }

    /// Point sizes and scales actool generates from a single-size master for iOS.
    private static let generatedSizes: [(idiom: Idiom, points: Double, scale: Int)] = [
        (.iphone, 20, 2), (.iphone, 20, 3),
        (.iphone, 29, 2), (.iphone, 29, 3),
        (.iphone, 40, 2), (.iphone, 40, 3),
        (.iphone, 60, 2), (.iphone, 60, 3),
        (.ipad, 20, 1), (.ipad, 20, 2),
        (.ipad, 29, 1), (.ipad, 29, 2),
        (.ipad, 40, 1), (.ipad, 40, 2),
        (.ipad, 76, 1), (.ipad, 76, 2),
        (.ipad, 83.5, 2),
    ]

    private static func expandMaster(
        _ master: PNGResizer.Bitmap, filename: String, appIcon: LoadedAppIcon
    ) throws -> [Entry] {
        guard master.width == 1024, master.height == 1024 else {
            throw XCAssetCompilerError.appIconSourceSizeMismatch(
                asset: appIcon.name,
                filename: filename,
                expected: "1024x1024",
                actual: "\(master.width)x\(master.height)"
            )
        }
        var resized: [Int: PNGResizer.Bitmap] = [:]
        var out: [Entry] = []
        for size in generatedSizes {
            let pixels = Int((size.points * Double(size.scale)).rounded())
            if resized[pixels] == nil {
                resized[pixels] = PNGResizer.resize(master, width: pixels, height: pixels)
            }
            let suffix = size.scale == 1 ? "" : "@\(size.scale)x"
            let name = "\(formatSize(size.points))x\(formatSize(size.points))"
            out.append(Entry(
                idiom: size.idiom,
                pointSize: size.points,
                scale: size.scale,
                sourceName: "\(appIcon.name)-\(name)\(suffix).png",
                image: resized[pixels]!
            ))
        }
        // The store icon is the master itself.
        out.append(Entry(idiom: .marketing, pointSize: 1024, scale: 1, sourceName: filename, image: master))
        return out
    }

    private static func formatSize(_ n: Double) -> String {
        let rounded = n.rounded()
        if abs(n - rounded) < 0.001 {
            return String(format: "%.0f", n)
        }
        return String(format: "%g", n)
    }
}
