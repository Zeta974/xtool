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
    /// Compiles an icon set like actool (Xcode 26.6, AppIconProbe, IconVariantsProbe and
    /// CatalogKeysProbe). In the car: every image, also those for devices the app isn't for,
    /// a universal one once for each target device, and for each device a multi-sized image
    /// rendition listing its sizes. Next to it: two PNGs, listed in Info.plist.
    ///
    /// `targetDevices` is actool's `--target-device`; empty means iPhone and iPad.
    static func emit(
        _ appIcon: LoadedAppIcon,
        targetDevices: Set<TargetDevice> = [],
        standaloneIcons: AppIconSelection.StandaloneIcons = .default
    ) throws -> AppIconPlistResult {
        let name = appIcon.name
        let (images, warnings) = try iconImages(of: appIcon)
        guard !images.isEmpty else {
            return AppIconPlistResult(
                infoPlistAdditions: [:], iconName: name, iconFiles: [], looseFiles: [], multiSized: [],
                warnings: warnings + ["app icon '\(name)' has no images"]
            )
        }
        let targets = [Idiom.iphone, .ipad].filter { idiom in
            targetDevices.isEmpty || targetDevices.contains { $0.rawValue == idiom.rawValue }
        }
        let entries = entries(for: images, targets: targets)

        let sizes = Set(entries.map(\.pointSize)).sorted()
        func index(of pointSize: Double) -> UInt16 { UInt16(sizes.firstIndex(of: pointSize)! + 1) }
        // Dark and tinted versions aren't mentioned here.
        let slots = Dictionary(grouping: entries.filter { $0.appearance == AppearanceKeys.any }) {
            DeviceSlot(idiom: $0.idiom, subtype: $0.subtype)
        }
        let multiSized = slots.map { slot, entries in
            MultiSizedIcon(
                idiom: slot.idiom,
                subtype: slot.subtype,
                sizes: Set(entries.map(\.pointSize)).sorted().map {
                    .init(width: UInt32($0), height: UInt32($0), index: index(of: $0))
                }
            )
        }

        let loose = looseIcons(from: images, standaloneIcons: standaloneIcons)
        return AppIconPlistResult(
            infoPlistAdditions: infoPlistAdditions(
                name: name, loose: loose,
                isForPad: targets.contains(.ipad) || images.contains { $0.idiom == .ipad }
            ),
            iconName: name,
            iconFiles: entries.map { entry in
                IconFile(
                    idiom: entry.idiom, subtype: entry.subtype, scale: entry.scale, sourceName: entry.sourceName,
                    image: entry.image, iconIndex: index(of: entry.pointSize), appearance: entry.appearance
                )
            },
            looseFiles: loose.map { icon in
                LooseFile(name: icon.fileName(iconName: name), data: AppleIconPNG.encode(
                    icon.image, isGenerated: icon.isGenerated, isGray: icon.isGray && !icon.isGenerated
                ))
            },
            multiSized: multiSized,
            warnings: warnings
        )
    }

    /// The images as the car stores them.
    private static func entries(for images: [Entry], targets: [Idiom]) -> [Entry] {
        var entries: [Entry] = []
        for image in images {
            for idiom in image.idiom == .universal ? targets : [image.idiom] {
                var entry = image
                entry.idiom = idiom
                if !entries.contains(where: { $0.isSameSlot(as: entry) }) { entries.append(entry) }
            }
        }
        // The iPhones with a 1792 pixel high screen have scale 2, but show icons of 90 points.
        return entries + entries.filter { $0.idiom == .iphone && $0.pointSize == 60 && $0.scale == 3 }.map { entry in
            var tall = entry
            tall.pointSize = 90
            tall.scale = 2
            tall.subtype = 1792
            return tall
        }
    }

    /// The images to write as PNGs. By default 60pt @2x for iPhone and 76pt @2x for iPad,
    /// whatever the target devices; made from the 1024 pixel image if there are none, or if
    /// the icon has dark or tinted versions.
    private static func looseIcons(
        from images: [Entry], standaloneIcons: AppIconSelection.StandaloneIcons
    ) -> [Entry] {
        guard standaloneIcons != .none else { return [] }
        let master = images.first {
            $0.idiom == .universal && $0.pointSize == 1024 && $0.appearance == AppearanceKeys.any
        }
        let hasVersions = images.contains { $0.appearance != AppearanceKeys.any }
        let sized = images.filter {
            $0.appearance == AppearanceKeys.any && $0.pointSize < 1024 && !(hasVersions && master != nil)
        }

        let usual = [(Idiom.iphone, 60.0), (.ipad, 76.0)].compactMap { idiom, pointSize -> Entry? in
            let image = [idiom, .universal].lazy.compactMap { idiom in
                sized.first { $0.idiom == idiom && $0.pointSize == pointSize && $0.scale == 2 }
            }.first
            if var image {
                image.idiom = idiom
                return image
            }
            guard var image = master else { return nil }
            image.idiom = idiom
            image.pointSize = pointSize
            image.scale = 2
            image.image = PNGResizer.resize(image.image, width: Int(pointSize) * 2, height: Int(pointSize) * 2)
            image.isGenerated = true
            return image
        }
        guard standaloneIcons == .all else { return usual }
        // Every image, and the 1024 pixel one only with its versions.
        let all = sized + (hasVersions ? [master].compactMap { $0 } : [])
        return all.reduce(into: usual) { icons, icon in
            if !icons.contains(where: { $0.fileName(iconName: "") == icon.fileName(iconName: "") }) {
                icons.append(icon)
            }
        }
    }

    private static func infoPlistAdditions(
        name: String, loose: [Entry], isForPad: Bool
    ) -> [String: any Sendable] {
        func icon(named: Bool, files: [Entry]) -> [String: any Sendable] {
            var icon: [String: any Sendable] = [:]
            if named { icon["CFBundleIconName"] = name }
            if !files.isEmpty { icon["CFBundleIconFiles"] = Set(files.map { $0.baseName(iconName: name) }).sorted() }
            return ["CFBundlePrimaryIcon": icon]
        }
        var additions: [String: any Sendable] = [
            "CFBundleIcons": icon(named: true, files: loose.filter { $0.idiom != .ipad }),
        ]
        // The iPad falls back to the iPhone's files. They are only listed next to its own, and
        // not when the 1024 pixel image is there.
        let hasPadFiles = loose.contains { $0.idiom == .ipad }
        let hasMaster = loose.contains { $0.pointSize == 1024 }
        if isForPad || hasPadFiles {
            additions["CFBundleIcons~ipad"] = icon(
                named: isForPad, files: hasPadFiles ? loose.filter { !(hasMaster && $0.idiom == .iphone) } : []
            )
        }
        return additions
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

    private static func decode(_ data: Data, filename: String, appIcon: LoadedAppIcon) throws -> PNGResizer.Bitmap {
        guard SourceFormat.detect(filename: filename) == .png else {
            throw XCAssetCompilerError.unsupportedAppIconSource(asset: appIcon.name, filename: filename)
        }
        return try PNGResizer.decode(data)
    }

    private struct DeviceSlot: Hashable {
        var idiom: Idiom
        var subtype: UInt16
    }

    private struct Entry {
        var idiom: Idiom
        var pointSize: Double
        var subtype: UInt16 = 0
        var scale: Int
        var appearance: UInt16
        var sourceName: String
        var image: PNGResizer.Bitmap
        /// Whether the source is a gray PNG without transparency.
        var isGray: Bool
        /// Whether the image was scaled from the 1024 pixel one.
        var isGenerated = false

        func isSameSlot(as other: Entry) -> Bool {
            idiom == other.idiom && pointSize == other.pointSize && scale == other.scale
                && appearance == other.appearance
        }

        /// The name in Info.plist.
        func baseName(iconName: String) -> String {
            let points = String(format: "%g", pointSize)
            return "\(iconName)\(points)x\(points)"
        }

        func fileName(iconName: String) -> String {
            baseName(iconName: iconName) + (scale == 1 ? "" : "@\(scale)x") + (idiom == .ipad ? "~ipad" : "") + ".png"
        }
    }

    /// The sizes in points that Xcode has places for. An image of another size isn't used.
    private static let pointSizes: [Idiom: Set<Double>] = [
        .iphone: [20, 29, 40, 57, 60],
        .ipad: [20, 29, 40, 50, 72, 76, 83.5],
        .universal: [20, 29, 38, 40, 60, 64, 68, 76, 83.5, 1024],
    ]

    /// The usable images of an icon set. Dark and tinted versions that can't be read are left
    /// out with a warning: the app still has its default icon.
    private static func iconImages(of appIcon: LoadedAppIcon) throws -> (images: [Entry], warnings: [String]) {
        var images: [Entry] = []
        var warnings: [String] = []
        for image in appIcon.contents.images {
            if let platform = image.platform, platform != "ios" {
                throw XCAssetCompilerError.unsupportedAppIconPlatform(asset: appIcon.name, platform: platform)
            }
            let appearance = Appearance.keyValue(image.appearances)
            // Only the images for all devices can have dark and tinted versions.
            if !(image.appearances ?? []).isEmpty, image.idiom != .universal || appearance == AppearanceKeys.any {
                continue
            }
            // An empty slot in Xcode.
            guard let filename = image.filename, !filename.isEmpty else { continue }

            guard let (points, _) = image.pointSize, let scale = image.scale?.factor ?? (points == 1024 ? 1 : nil) else {
                throw XCAssetCompilerError.appIconSizeMissing(asset: appIcon.name, size: image.size)
            }
            let data: Data, bitmap: PNGResizer.Bitmap
            do {
                let source = appIcon.directory.appendingPathComponent(filename)
                guard FileManager.default.fileExists(atPath: source.path) else {
                    throw XCAssetCompilerError.missingReferencedFile(asset: appIcon.name, filename: filename)
                }
                data = try Data(contentsOf: source)
                bitmap = try decode(data, filename: filename, appIcon: appIcon)
            } catch where appearance != AppearanceKeys.any {
                warnings.append("skipping '\(filename)' of app icon '\(appIcon.name)': \(error)")
                continue
            }

            let pixels = Int((points * Double(scale)).rounded())
            guard bitmap.width == pixels, bitmap.height == pixels else {
                warnings.append(
                    "\(appIcon.name).appiconset/\(filename) is \(bitmap.width)x\(bitmap.height)"
                        + " but should be \(pixels)x\(pixels)."
                )
                continue
            }
            let entry = Entry(
                idiom: image.idiom, pointSize: points, scale: scale, appearance: appearance,
                sourceName: filename, image: bitmap, isGray: AppleIconPNG.isGray(data)
            )
            if pointSizes[image.idiom]?.contains(points) == false || images.contains(where: { $0.isSameSlot(as: entry) }) {
                warnings.append("The app icon set \"\(appIcon.name)\" has an unassigned child.")
            } else {
                images.append(entry)
            }
        }
        return (images, warnings)
    }
}
