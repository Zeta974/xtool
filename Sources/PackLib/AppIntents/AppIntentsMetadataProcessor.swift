import Foundation

/// Xcode's `appintentsmetadataprocessor` command line, as SwiftBuild runs it after linking
/// (`ExtractAppIntentsMetadata`): reads the `.swiftconstvalues` listed in
/// `--swift-const-vals-list` and writes `Metadata.appintents` into `--output`, with the
/// same generator as the converter path (``AppIntentsMetadata``).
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
        var values: [String: String] = [:]
        var lists: [URL] = []
        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            index += 1
            // Every option this tool reads takes a value; flags without one are skipped.
            guard argument.hasPrefix("--"), index < arguments.endIndex,
                  !arguments[index].hasPrefix("--") else { continue }
            values[argument] = arguments[index]
            if argument == "--swift-const-vals-list" { lists.append(url(arguments[index])) }
            index += 1
        }
        guard let output = values["--output"] else {
            throw ProcessorError("appintentsmetadataprocessor: missing --output")
        }
        self.output = url(output)
        self.constValuesLists = lists
        self.bundleIdentifier = values["--bundle-identifier"]
        self.moduleName = values["--module-name"]
        self.xcodeBuild = values["--xcode-version"].flatMap { $0.isEmpty ? nil : $0 }
    }

    package func run() throws -> Result {
        let fileManager = FileManager.default
        var entries: [JSONValue] = []
        // Every architecture compiles the same sources: their values are the same.
        if let list = constValuesLists.first.flatMap({ try? String(contentsOf: $0, encoding: .utf8) }) {
            for line in list.split(whereSeparator: \.isNewline) where !line.isEmpty {
                // SwiftBuild escapes paths with backslashes; the processor drops them all.
                let file = URL(fileURLWithPath: line.replacingOccurrences(of: "\\", with: ""))
                // Files of sources without compile-time values may be missing or empty.
                guard let data = try? Data(contentsOf: file), !data.isEmpty else { continue }
                entries += try JSONValue(parsing: data).array ?? []
            }
        }

        let info = (try? PropertyListSerialization.propertyList(
            from: Data(contentsOf: output.appendingPathComponent("Info.plist")), format: nil
        )) as? [String: Any] ?? [:]
        let context = AppIntentsMetadata.Context(
            bundleIdentifier: bundleIdentifier ?? info["CFBundleIdentifier"] as? String ?? "",
            applicationName: info["CFBundleDisplayName"] as? String
                ?? info["CFBundleName"] as? String ?? moduleName ?? "",
            developmentLanguage: info["CFBundleDevelopmentRegion"] as? String ?? "en",
            toolsVersion: xcodeBuild ?? info["DTXcodeBuild"] as? String ?? AppIntentsPackStep.defaultToolsVersion
        )
        guard let result = AppIntentsMetadata(context: context).generate(entries: entries) else {
            return Result(written: [], warnings: [])
        }

        let directory = output.appendingPathComponent("Metadata.appintents", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, data) in result.files {
            try data.write(to: directory.appendingPathComponent(name))
        }
        var warnings: [String] = []
        let product = moduleName ?? output.deletingPathExtension().lastPathComponent
        if !result.unsupported.isEmpty {
            warnings.append("""
            App Intents of \(product) differ from Xcode's: left out of Metadata.appintents:
            \(result.unsupported.map { "  - \($0)" }.joined(separator: "\n"))
            """)
        }
        if result.files["root.ssu.yaml"] != nil {
            warnings.append("""
            \(product): Siri's compiled App Shortcut phrases (nlu.appintents) aren't \
            generated yet; the shortcuts show in Shortcuts and Spotlight
            """)
        }
        return Result(written: result.files.keys.sorted(), warnings: warnings)
    }

    struct ProcessorError: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }
}
