import Foundation

/// Xcode's `appintentsmetadataprocessor` command line, as SwiftBuild runs it after linking
/// (`ExtractAppIntentsMetadata`): reads the `.swiftconstvalues` listed in
/// `--swift-const-vals-list` and writes `Metadata.appintents` into `--output`, with the
/// same generator as the converter path (``AppIntentsMetadata``). `root.ssu.yaml` is left to
/// ``AppIntentsTrainingProcessor``, as in Xcode.
package struct AppIntentsMetadataProcessor: Sendable {
    package var output: URL
    /// One list per architecture and variant, as SwiftBuild repeats the option.
    package var constValuesLists: [URL]
    package var bundleIdentifier: String?
    package var moduleName: String?
    package var xcodeBuild: String?

    package struct Result: Sendable {
        package var written: [String]
        package var warnings: [String]
    }

    package init(arguments: [String], workingDirectory: URL) throws {
        func url(_ path: String) -> URL {
            URL(fileURLWithPath: path, relativeTo: workingDirectory).standardizedFileURL
        }
        let (values, lists) = Self.parse(arguments)
        guard let output = values["--output"] else {
            throw ProcessorError("appintentsmetadataprocessor: missing --output")
        }
        self.output = url(output)
        self.constValuesLists = lists.map(url)
        self.bundleIdentifier = values["--bundle-identifier"]
        self.moduleName = values["--module-name"]
        self.xcodeBuild = values["--xcode-version"].flatMap { $0.isEmpty ? nil : $0 }
    }

    package func run() throws -> Result {
        guard let result = try Self.generate(
            constValuesList: constValuesLists.first, // the same values for every architecture
            bundle: output,
            bundleIdentifier: bundleIdentifier,
            moduleName: moduleName,
            xcodeBuild: xcodeBuild
        ) else {
            return Result(written: [], warnings: [])
        }

        let directory = output.appendingPathComponent("Metadata.appintents", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = result.files.filter { $0.key != AppIntentsTrainingProcessor.phrasesFileName }
        for (name, data) in files {
            try data.write(to: directory.appendingPathComponent(name))
        }
        var warnings: [String] = []
        if !result.unsupported.isEmpty {
            // On one line: SwiftBuild only shows the first line of a tool's warning.
            let product = moduleName ?? output.deletingPathExtension().lastPathComponent
            warnings.append("""
            App Intents of \(product) differ from Xcode's: left out of Metadata.appintents: \
            \(result.unsupported.joined(separator: "; "))
            """)
        }
        return Result(written: files.keys.sorted(), warnings: warnings)
    }

    /// The options with a value, and every `--swift-const-vals-list`.
    static func parse(_ arguments: [String]) -> (values: [String: String], constValuesLists: [String]) {
        var values: [String: String] = [:]
        var lists: [String] = []
        for (option, value) in zip(arguments, arguments.dropFirst())
        where option.hasPrefix("--") && !value.hasPrefix("--") {
            values[option] = value
            if option == "--swift-const-vals-list" { lists.append(value) }
        }
        return (values, lists)
    }

    /// Runs the generator on the `.swiftconstvalues` named in a list file, with the names and
    /// translations of the built bundle.
    static func generate(
        constValuesList: URL?,
        bundle: URL,
        bundleIdentifier: String?,
        moduleName: String?,
        xcodeBuild: String?
    ) throws -> AppIntentsMetadata.Result? {
        var entries: [JSONValue] = []
        if let constValuesList, let list = try? String(contentsOf: constValuesList, encoding: .utf8) {
            for line in list.split(whereSeparator: \.isNewline) {
                // SwiftBuild escapes paths with backslashes; the processor drops them all.
                let file = URL(fileURLWithPath: line.replacingOccurrences(of: "\\", with: ""))
                // Files of sources without compile-time values may be missing or empty.
                guard let data = try? Data(contentsOf: file), !data.isEmpty else { continue }
                entries += try JSONValue(parsing: data).array ?? []
            }
        }
        let info = (try? PropertyListSerialization.propertyList(
            from: Data(contentsOf: bundle.appendingPathComponent("Info.plist")), format: nil
        )) as? [String: Any] ?? [:]
        let context = AppIntentsMetadata.Context(
            bundleIdentifier: bundleIdentifier ?? info["CFBundleIdentifier"] as? String ?? "",
            applicationName: info["CFBundleDisplayName"] as? String
                ?? info["CFBundleName"] as? String ?? moduleName ?? "",
            developmentLanguage: info["CFBundleDevelopmentRegion"] as? String ?? "en",
            toolsVersion: xcodeBuild ?? info["DTXcodeBuild"] as? String ?? AppIntentsPackStep.defaultToolsVersion,
            localizations: AppIntentsPackStep.localizations(in: bundle)
        )
        return AppIntentsMetadata(context: context).generate(entries: entries)
    }

    struct ProcessorError: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }
}

/// Xcode's `appintentsnltrainingprocessor` command line, which SwiftBuild runs once
/// `Metadata.appintents` and the bundle's Info.plist and App Shortcut strings are in place:
/// writes the App Shortcut phrases (`root.ssu.yaml`) and compiles them for Siri
/// (`nlu.appintents`, see ``SiriPhrases``).
package struct AppIntentsTrainingProcessor: Sendable {
    static let phrasesFileName = "root.ssu.yaml"

    package var product: URL
    /// `<target>.build/ssu`
    package var temporaryDirectory: URL
    package var bundleIdentifier: String?

    package init(arguments: [String], workingDirectory: URL) throws {
        let values = AppIntentsMetadataProcessor.parse(arguments).values
        guard let product = values["--product-path"], let temporary = values["--temp-dir-path"] else {
            throw AppIntentsMetadataProcessor.ProcessorError(
                "appintentsnltrainingprocessor: missing --product-path or --temp-dir-path"
            )
        }
        self.product = URL(fileURLWithPath: product, relativeTo: workingDirectory).standardizedFileURL
        self.temporaryDirectory = URL(fileURLWithPath: temporary, relativeTo: workingDirectory).standardizedFileURL
        self.bundleIdentifier = values["--bundle-id"]
    }

    package func run() throws -> AppIntentsMetadataProcessor.Result {
        let metadata = product.appendingPathComponent("Metadata.appintents", isDirectory: true)
        let result = try AppIntentsMetadataProcessor.generate(
            constValuesList: constValuesList(),
            bundle: product,
            bundleIdentifier: bundleIdentifier,
            moduleName: nil,
            xcodeBuild: nil
        )
        try removePreviousPhrases()
        guard let data = result?.files[Self.phrasesFileName] else {
            return .init(written: [], warnings: [])
        }
        // Xcode writes the file to the target's temporary directory, then copies it.
        for directory in [temporaryDirectory, metadata] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(Self.phrasesFileName))
        }
        let phrases = try SiriPhrases(ssuYAML: data)
        let written = try phrases.write(to: product)
        var warnings: [String] = []
        if !phrases.unsupportedLanguages.isEmpty {
            warnings.append("""
            \(product.deletingPathExtension().lastPathComponent): Siri's compiled App Shortcut phrases \
            (nlu.appintents) aren't generated for \(phrases.unsupportedLanguages.joined(separator: ", ")) yet; \
            the shortcuts still show in Shortcuts and Spotlight
            """)
        }
        return .init(written: [Self.phrasesFileName] + written, warnings: warnings)
    }

    /// Removes what an earlier build wrote, which may have had other languages or shortcuts.
    private func removePreviousPhrases() throws {
        let fileManager = FileManager.default
        let folders = try fileManager.contentsOfDirectory(at: product, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "lproj" }
            .map { $0.appendingPathComponent("nlu.appintents") }
        let metadata = product.appendingPathComponent("Metadata.appintents", isDirectory: true)
        let files = [Self.phrasesFileName, "nlu"].map { metadata.appendingPathComponent($0) }
        for url in folders + files where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    /// The list SwiftBuild wrote for the metadata step, which this tool isn't given:
    /// `<target>.build/Objects-<variant>/<arch>/<product>.SwiftConstValuesFileList`.
    private func constValuesList() -> URL? {
        let target = temporaryDirectory.deletingLastPathComponent()
        func children(_ url: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.path < $1.path }
        }
        return children(target)
            .filter { $0.lastPathComponent.hasPrefix("Objects-") }
            .flatMap(children)
            .flatMap(children)
            .first { $0.pathExtension == "SwiftConstValuesFileList" }
    }
}
