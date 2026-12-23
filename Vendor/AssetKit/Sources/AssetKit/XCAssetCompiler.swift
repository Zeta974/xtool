import Foundation

public struct CompileResult: Sendable {
    /// The compiled `Assets.car` bytes. Always present, even if the catalog
    /// contained no assets (callers receive a structurally valid empty CAR).
    public var carData: Data

    /// Glue needed to ship an `.appiconset` as part of an iOS app bundle.
    /// `nil` if the catalog doesn't have the primary icon of the compiler's `appIcons`.
    public var appIconBundle: AppIconBundle?

    /// What was left out of the car.
    public var warnings: [String]

    public init(carData: Data, appIconBundle: AppIconBundle? = nil, warnings: [String] = []) {
        self.carData = carData
        self.appIconBundle = appIconBundle
        self.warnings = warnings
    }
}

/// iOS-app-bundle glue derived from the catalog's `.appiconset`. The .car
/// alone is not enough to ship an iOS app icon: SpringBoard's icon-render
/// pipeline falls back to a set of loose PNGs in the bundle root, and the
/// `Info.plist` must declare them.
public struct AppIconBundle: Sendable {
    /// The basename of the `.appiconset` (e.g. "AppIcon"), used as the
    /// `CFBundleIconName` value.
    public var primaryIconName: String

    /// Plist keys to merge into the app's `Info.plist`. Includes
    /// `CFBundleIconName`, `CFBundleIcons`, `CFBundleIcons~ipad`, and the
    /// flat `CFBundleIconFiles` fallback list.
    public var infoPlistAdditions: [String: any Sendable]

    /// Loose PNG files that must be copied into the app bundle root
    /// alongside `Assets.car`, named per `CFBundleIconFiles` entries (e.g.
    /// `AppIcon60x60@2x.png`). SpringBoard's icon-rendering pipeline reads
    /// these directly when CoreUI's rendition lookup misses (which happens
    /// when our CRC32-derived NameIdentifier differs from actool's hash) --
    /// without these files, home-screen icons fail to render.
    public var looseFiles: [LooseFile]

    public init(
        primaryIconName: String,
        infoPlistAdditions: [String: any Sendable],
        looseFiles: [LooseFile]
    ) {
        self.primaryIconName = primaryIconName
        self.infoPlistAdditions = infoPlistAdditions
        self.looseFiles = looseFiles
    }
}

public struct LooseFile: Sendable {
    /// Filename relative to the app bundle root (e.g. "AppIcon60x60@2x.png").
    public var name: String
    public var data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }
}

public struct XCAssetCompiler: Sendable {
    public var deploymentTarget: String
    /// Strategy used to rasterise `.svg` sources to PNG bytes. Defaults to
    /// `defaultSVGRasterizer()` (`rsvg-convert` where processes can run). Replace
    /// when you need a different rasteriser (no PATH dep, different
    /// performance profile, sandbox restrictions, etc).
    public var svgRasterizer: any SVGRasterizer
    /// Strategy used to rasterise `.pdf` sources. Defaults to
    /// `defaultPDFRasterizer()` (`pdftocairo` where processes can run).
    public var pdfRasterizer: any PDFRasterizer
    /// The devices to compile for, like actool's `--target-device`. Empty compiles for
    /// iPhone and iPad and drops nothing.
    public var targetDevices: Set<TargetDevice>
    /// The app icon sets to compile. The others are left out, as in actool.
    public var appIcons: AppIconSelection

    public init(
        deploymentTarget: String,
        svgRasterizer: any SVGRasterizer = defaultSVGRasterizer(),
        pdfRasterizer: any PDFRasterizer = defaultPDFRasterizer(),
        targetDevices: Set<TargetDevice> = [],
        appIcons: AppIconSelection = AppIconSelection()
    ) {
        self.deploymentTarget = deploymentTarget
        self.svgRasterizer = svgRasterizer
        self.pdfRasterizer = pdfRasterizer
        self.targetDevices = targetDevices
        self.appIcons = appIcons
    }

    public func compile(catalog catalogURL: URL) async throws -> CompileResult {
        let loader = CatalogLoader(targetDevices: targetDevices, appIcons: appIcons)
        let loaded = try await loader.load(catalog: catalogURL)

        var renditions: [Rendition] = []

        renditions += try await loaded.imageSets.parallelMap { [svgRasterizer, pdfRasterizer] imageSet in
            try ImageRenderer.renditions(
                for: imageSet,
                svgRasterizer: svgRasterizer,
                pdfRasterizer: pdfRasterizer
            )
        }.flatMap { $0 }
        for colorSet in loaded.colorSets {
            renditions.append(contentsOf: try ColorRenderer.renditions(for: colorSet))
        }
        for dataSet in loaded.dataSets {
            renditions.append(contentsOf: try DataRenderer.renditions(for: dataSet))
        }
        renditions += try await loaded.symbolSets.parallelMap(SymbolRenderer.renditions(for:)).flatMap { $0 }

        var warnings: [String] = []
        var appIconBundle: AppIconBundle?
        if let appIcon = loaded.appIcon {
            let plist = try AppIconPlistEmitter.emit(
                appIcon, targetDevices: targetDevices, standaloneIcons: appIcons.standaloneIcons
            )
            renditions.append(contentsOf: Self.renditions(for: appIcon, plist: plist))
            warnings += plist.warnings

            var looseFiles: [LooseFile] = plist.looseFiles ?? []
            var seen: Set<String> = []
            for file in plist.iconFiles where plist.looseFiles == nil {
                let suffix = file.scale == 1 ? "" : "@\(file.scale)x"
                let target = "\(file.outputName)\(suffix).png"
                // iPhone and iPad entries can share a name (and, when generated, pixels).
                if seen.insert(target).inserted {
                    looseFiles.append(LooseFile(name: target, data: AppleIconPNG.encode(file.image)))
                }
            }

            var infoPlistAdditions = plist.infoPlistAdditions
            AppIconPlistEmitter.addAlternates(loaded.alternateAppIcons.map(\.name), to: &infoPlistAdditions)
            appIconBundle = AppIconBundle(
                primaryIconName: plist.iconName,
                infoPlistAdditions: infoPlistAdditions,
                looseFiles: looseFiles
            )
        }
        for alternate in loaded.alternateAppIcons {
            // Without loose PNGs, which would only be thrown away.
            let plist = try AppIconPlistEmitter.emit(alternate, targetDevices: targetDevices, standaloneIcons: .none)
            renditions.append(contentsOf: Self.renditions(for: alternate, plist: plist))
            warnings += plist.warnings
        }

        let writer = CARWriter(deploymentTarget: deploymentTarget, renditions: renditions)
        let bytes = try await writer.write()

        return CompileResult(carData: bytes, appIconBundle: appIconBundle, warnings: warnings)
    }

    private static func renditions(for appIcon: LoadedAppIcon, plist: AppIconPlistResult) -> [Rendition] {
        ImageRenderer.appIconRenditions(for: appIcon, files: plist.iconFiles) + plist.multiSizeIdioms.map { idiom in
            Rendition(
                name: appIcon.name, idiom: idiom, scale: .x1, appearance: 0, gamut: nil,
                body: .multiSized(MultiSizedBody(sizes: plist.multiSizes))
            )
        }
    }
}
