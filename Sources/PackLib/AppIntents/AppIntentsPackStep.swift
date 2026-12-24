import Foundation
import XUtils

/// Xcode's "Extract App Intents Metadata" step for one product of the build: reads the
/// `.swiftconstvalues` of the product's own modules and writes `Metadata.appintents`
/// into its bundle.
struct AppIntentsPackStep: Sendable {
    var product: Plan.Product
    var buildSystem: BuildSystem
    var configuration: BuildConfiguration
    var warn: @Sendable (String) -> Void = { stderrPrint("warning: \($0)") }

    /// Used when the SDK doesn't say which Xcode it came from: the build of Xcode 26.6.
    static let defaultToolsVersion = "17F113"

    /// Name of the protocol list given to the compiler, as Xcode names it per target.
    static let protocolsFileName = "const_extract_protocols.json"

    /// Swift flags that make the native build system write `.swiftconstvalues` next to the
    /// objects, as Xcode's build does (SwiftBuild adds them itself).
    static func compilerArguments(protocolsFile: URL) -> [String] {
        [
            "-Xswiftc", "-emit-const-values",
            "-Xswiftc", "-Xfrontend", "-Xswiftc", "-const-gather-protocols-file",
            "-Xswiftc", "-Xfrontend", "-Xswiftc", protocolsFile.path,
        ]
    }

    func run(productDir: URL, buildDir: URL) throws {
        let output = productDir.appendingPathComponent("Metadata.appintents", isDirectory: true)
        // An index the project bundles itself (e.g. one made by Xcode) wins over the generated one.
        if FileManager.default.fileExists(atPath: output.path) { return }

        var files: [URL] = []
        for module in product.modules {
            files += constValuesFiles(module: module, buildDir: buildDir)
        }
        guard !files.isEmpty else { return }
        var entries: [JSONValue] = []
        for file in files {
            entries += try JSONValue(parsing: Data(contentsOf: file)).array ?? []
        }

        let info = (try? PropertyListSerialization.propertyList(
            from: Data(contentsOf: productDir.appendingPathComponent("Info.plist")), format: nil
        )) as? [String: Any] ?? [:]
        let context = AppIntentsMetadata.Context(
            bundleIdentifier: info["CFBundleIdentifier"] as? String ?? product.bundleID,
            applicationName: info["CFBundleDisplayName"] as? String
                ?? info["CFBundleName"] as? String ?? product.product,
            developmentLanguage: info["CFBundleDevelopmentRegion"] as? String ?? "en",
            toolsVersion: info["DTXcodeBuild"] as? String ?? Self.defaultToolsVersion,
            localizations: Self.localizations(in: productDir)
        )
        guard let result = AppIntentsMetadata(context: context).generate(entries: entries) else { return }

        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (name, data) in result.files {
            try data.write(to: output.appendingPathComponent(name))
        }
        if !result.unsupported.isEmpty {
            warn("""
            App Intents of \(product.product) differ from Xcode's: left out of Metadata.appintents:
            \(result.unsupported.map { "  - \($0)" }.joined(separator: "\n"))
            """)
        }
        if let ssuYAML = result.files["root.ssu.yaml"] {
            let phrases = try SiriPhrases(ssuYAML: ssuYAML)
            try phrases.write(to: productDir)
            if !phrases.unsupportedLanguages.isEmpty {
                warn("""
                \(product.product): Siri's compiled App Shortcut phrases (nlu.appintents) aren't generated \
                for \(phrases.unsupportedLanguages.joined(separator: ", ")) yet; the shortcuts still show \
                in Shortcuts and Spotlight
                """)
            }
        }
    }

    /// The strings App Intents use, from the bundle's compiled `<lang>.lproj` folders.
    static func localizations(in productDir: URL) -> [String: AppIntentsMetadata.Localization] {
        func strings(_ url: URL) -> [String: String] {
            guard let data = try? Data(contentsOf: url) else { return [:] }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String] ?? [:]
        }
        let folders = (try? FileManager.default.contentsOfDirectory(at: productDir, includingPropertiesForKeys: nil)) ?? []
        var localizations: [String: AppIntentsMetadata.Localization] = [:]
        for folder in folders where folder.pathExtension == "lproj" {
            let infoPlist = strings(folder.appendingPathComponent("InfoPlist.strings"))
            localizations[folder.deletingPathExtension().lastPathComponent] = AppIntentsMetadata.Localization(
                shortcutPhrases: strings(folder.appendingPathComponent("AppShortcuts.strings")),
                strings: strings(folder.appendingPathComponent("Localizable.strings")),
                applicationName: infoPlist["CFBundleDisplayName"] ?? infoPlist["CFBundleName"]
            )
        }
        return localizations
    }

    /// The module's `.swiftconstvalues` from the current build: one per source file in
    /// debug builds, one for the module in whole-module (release) builds.
    private func constValuesFiles(module: String, buildDir: URL) -> [URL] {
        let fileManager = FileManager.default
        func children(_ url: URL) -> [URL] {
            (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        }
        var directories: [URL] = []
        switch buildSystem {
        case .swiftPM:
            directories = [buildDir.appendingPathComponent("\(module).build", isDirectory: true)]
        case .swiftBuild:
            // .build/out/Intermediates.noindex/<Package>.build/<Config>-iphoneos/<Module>-t.build/Objects-normal/<arch>
            let intermediates = URL(fileURLWithPath: ".build/out/Intermediates.noindex", isDirectory: true)
            let config = "\(configuration.swiftBuildValue)-"
            for package in children(intermediates) {
                for configDir in children(package) where configDir.lastPathComponent.hasPrefix(config) {
                    let objects = configDir.appendingPathComponent("\(module)-t.build/Objects-normal")
                    directories += children(objects).prefix(1)
                }
            }
        }

        var files: [URL] = []
        for directory in directories {
            let candidates = children(directory).filter { $0.pathExtension == "swiftconstvalues" }
            // Skip files left over from sources that were removed since: SwiftPM lists the
            // module's current sources in `sources`.
            let sourceList = try? String(contentsOf: directory.appendingPathComponent("sources"), encoding: .utf8)
            let current = sourceList.map { list in
                Set(list.split(whereSeparator: \.isNewline).map {
                    URL(fileURLWithPath: String($0)).lastPathComponent + ".swiftconstvalues"
                } + ["\(module).swiftconstvalues"])
            }
            files += candidates
                .filter { current?.contains($0.lastPathComponent) ?? true }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        return files
    }
}
