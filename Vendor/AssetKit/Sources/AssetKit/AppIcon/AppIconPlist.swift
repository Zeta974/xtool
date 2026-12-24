import Foundation

struct AppIconPlistResult: Sendable {
    var infoPlistAdditions: [String: any Sendable]
    var iconName: String
    /// The icons compiled into the car.
    var iconFiles: [IconFile]
    /// The PNGs copied next to the car.
    var looseFiles: [LooseFile]
    /// The multi-sized image renditions: which sizes the car has for each device.
    var multiSized: [MultiSizedIcon]
    /// Dark or tinted versions that had to be left out.
    var warnings: [String] = []
}

/// The sizes of the icon for one kind of device.
struct MultiSizedIcon: Sendable {
    var idiom: Idiom
    var subtype: UInt16 = 0
    var sizes: [MultiSizedBody.Size]
}

struct IconFile: Sendable, Hashable {
    var idiom: Idiom
    /// The key's subtype, for an icon that only one iPhone height uses.
    var subtype: UInt16 = 0
    var scale: Int
    /// Name of the file the pixels came from, or the name actool would give a generated one.
    var sourceName: String
    var image: PNGResizer.Bitmap
    /// The key's icon index, see `BitmapBody.iconIndex`.
    var iconIndex: UInt16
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
        return try sized(appIcon, targetDevices: targetDevices, standaloneIcons: standaloneIcons)
    }

    /// An icon with one image per size as actool (Xcode 26.6, CatalogKeysProbe) compiles it:
    /// every image in the car, also those for devices the app isn't for, a multi-sized image
    /// rendition for each device listing its sizes, and the same loose PNGs and Info.plist
    /// keys as for a single-size icon, when the set has images of those sizes.
    private static func sized(
        _ appIcon: LoadedAppIcon,
        targetDevices: Set<TargetDevice>,
        standaloneIcons: AppIconSelection.StandaloneIcons
    ) throws -> AppIconPlistResult {
        let name = appIcon.name
        let devices = [Idiom.iphone, .ipad].filter { isTarget($0, of: targetDevices) }
        var (entries, warnings) = try iconEntries(for: appIcon, devices: devices)
        guard !entries.isEmpty else {
            return AppIconPlistResult(
                infoPlistAdditions: [:], iconName: name, iconFiles: [], looseFiles: [], multiSized: [],
                warnings: warnings + ["app icon '\(name)' has no images"]
            )
        }
        // The iPhones with a 1792 pixel high screen have scale 2, but show icons of 90 points.
        if var tall = entries.first(where: { $0.idiom == .iphone && $0.pointSize == 60 && $0.scale == 3 }) {
            tall.pointSize = 90
            tall.scale = 2
            tall.subtype = 1792
            entries.append(tall)
        }

        let sizes = Set(entries.map(\.pointSize)).sorted()
        func index(of pointSize: Double) -> UInt16 { UInt16(sizes.firstIndex(of: pointSize)! + 1) }
        let slots = Dictionary(grouping: entries) { DeviceSlot(idiom: $0.idiom, subtype: $0.subtype) }
        let multiSized = slots.map { slot, entries in
            MultiSizedIcon(
                idiom: slot.idiom,
                subtype: slot.subtype,
                sizes: Set(entries.map(\.pointSize)).sorted().map {
                    .init(width: UInt32($0), height: UInt32($0), index: index(of: $0))
                }
            )
        }

        // The PNGs: all sizes, or the two that Xcode always leaves next to the car, made from
        // the device's 1024 pixel image when the set doesn't have them.
        let generated = [(Idiom.iphone, 60.0), (.ipad, 76.0)].compactMap { idiom, pointSize -> Entry? in
            guard let master = entries.first(where: { $0.idiom == idiom && $0.pointSize == 1024 }) else { return nil }
            let pixels = Int(pointSize) * 2
            let entry = Entry(
                idiom: idiom, pointSize: pointSize, scale: 2, sourceName: master.sourceName,
                image: PNGResizer.resize(master.image, width: pixels, height: pixels), isGenerated: true
            )
            return entries.contains { $0.isSameSlot(as: entry) } ? nil : entry
        }
        let loose = (entries + generated).filter { entry in
            guard entry.subtype == 0 else { return false }
            return switch (standaloneIcons, entry.idiom) {
            case (.all, .iphone), (.all, .ipad): entry.pointSize < 1024
            case (.default, .iphone): entry.pointSize == 60 && entry.scale == 2
            case (.default, .ipad): entry.pointSize == 76 && entry.scale == 2
            default: false
            }
        }.sorted { ($0.pointSize, $0.scale) < ($1.pointSize, $1.scale) }
        func baseName(_ pointSize: Double) -> String {
            let points = String(format: "%g", pointSize)
            return "\(name)\(points)x\(points)"
        }
        func icon(sizesOf idioms: Set<Idiom>) -> [String: any Sendable] {
            let sizes = Set(loose.filter { idioms.contains($0.idiom) }.map(\.pointSize)).sorted()
            var icon: [String: any Sendable] = ["CFBundleIconName": name]
            if !sizes.isEmpty { icon["CFBundleIconFiles"] = sizes.map(baseName) }
            return ["CFBundlePrimaryIcon": icon]
        }
        var additions: [String: any Sendable] = ["CFBundleIcons": icon(sizesOf: [.iphone])]
        // The iPad falls back to the iPhone's files, which are only listed next to its own.
        if loose.contains(where: { $0.idiom == .ipad }) {
            additions["CFBundleIcons~ipad"] = icon(sizesOf: [.iphone, .ipad])
        } else if devices.contains(.ipad) || entries.contains(where: { $0.idiom == .ipad }) {
            additions["CFBundleIcons~ipad"] = icon(sizesOf: [])
        }
        return AppIconPlistResult(
            infoPlistAdditions: additions,
            iconName: name,
            iconFiles: entries.map { entry in
                IconFile(
                    idiom: entry.idiom, subtype: entry.subtype, scale: entry.scale, sourceName: entry.sourceName,
                    image: entry.image, iconIndex: index(of: entry.pointSize)
                )
            },
            looseFiles: loose.map { entry in
                LooseFile(
                    name: baseName(entry.pointSize) + (entry.scale == 1 ? "" : "@\(entry.scale)x")
                        + (entry.idiom == .ipad ? "~ipad" : "") + ".png",
                    data: AppleIconPNG.encode(entry.image, isGenerated: entry.isGenerated)
                )
            },
            multiSized: multiSized,
            warnings: warnings
        )
    }

    private struct DeviceSlot: Hashable {
        var idiom: Idiom
        var subtype: UInt16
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

    /// A single-size icon as actool (Xcode 26.3 and 26.6, e.g. AppIconProbe) compiles it:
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
        let idioms = [Idiom.iphone, .ipad].filter { isTarget($0, of: targetDevices) }
        let (variants, warnings) = singleSizeVariants(of: appIcon)
        let images = [(appearance: AppearanceKeys.any, filename: master.filename, image: decoded)] + variants
        let icons = idioms.flatMap { idiom in
            images.map { image in
                IconFile(
                    idiom: idiom, scale: 1, sourceName: image.filename,
                    image: image.image, iconIndex: 1, appearance: image.appearance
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
            multiSized: idioms.map { .init(idiom: $0, sizes: [.init(width: 1024, height: 1024, index: 1)]) },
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
        var subtype: UInt16 = 0
        var scale: Int
        var sourceName: String
        var image: PNGResizer.Bitmap
        /// Whether the image was scaled from a larger one.
        var isGenerated = false

        func isSameSlot(as other: Entry) -> Bool {
            idiom == other.idiom && pointSize == other.pointSize && scale == other.scale
        }
    }

    private static func isTarget(_ idiom: Idiom, of targetDevices: Set<TargetDevice>) -> Bool {
        targetDevices.isEmpty || targetDevices.contains { $0.rawValue == idiom.rawValue }
    }

    /// The images of an icon set, with a universal one repeated for each of `devices`.
    private static func iconEntries(
        for appIcon: LoadedAppIcon, devices: [Idiom]
    ) throws -> (entries: [Entry], warnings: [String]) {
        var entries: [Entry] = []
        var warnings: [String] = []
        for image in appIcon.contents.images {
            if let platform = image.platform, platform != "ios" {
                throw XCAssetCompilerError.unsupportedAppIconPlatform(asset: appIcon.name, platform: platform)
            }
            // Only single-size icons can have dark and tinted versions.
            if !(image.appearances ?? []).isEmpty { continue }

            // An empty slot in Xcode.
            guard let filename = image.filename, !filename.isEmpty else { continue }
            let src = appIcon.directory.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: src.path) else {
                throw XCAssetCompilerError.missingReferencedFile(asset: appIcon.name, filename: filename)
            }
            let bitmap = try decode(Data(contentsOf: src), filename: filename, appIcon: appIcon)

            guard let (points, _) = image.pointSize, let scale = image.scale?.factor ?? (points == 1024 ? 1 : nil) else {
                throw XCAssetCompilerError.appIconSizeMissing(asset: appIcon.name, size: image.size)
            }
            let pixels = Int((points * Double(scale)).rounded())
            guard bitmap.width == pixels, bitmap.height == pixels else {
                warnings.append(
                    "\(appIcon.name).appiconset/\(filename) is \(bitmap.width)x\(bitmap.height)"
                        + " but should be \(pixels)x\(pixels)."
                )
                continue
            }
            for idiom in image.idiom == .universal ? devices : [image.idiom] {
                let entry = Entry(idiom: idiom, pointSize: points, scale: scale, sourceName: filename, image: bitmap)
                if entries.contains(where: { $0.isSameSlot(as: entry) }) {
                    warnings.append("The app icon set \"\(appIcon.name)\" has an unassigned child.")
                } else {
                    entries.append(entry)
                }
            }
        }
        return (entries, warnings)
    }
}
