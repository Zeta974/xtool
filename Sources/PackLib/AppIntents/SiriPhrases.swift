import AssetKit
import Crypto
import Foundation
import Yams

/// Siri's compiled App Shortcut phrases (`nlu.appintents`), which Xcode's
/// `appintentsnltrainingprocessor` makes from `root.ssu.yaml`: per language, every phrase
/// spelled out with and without Siri's name, and phrases that aren't for the app.
package struct SiriPhrases: Sendable {
    /// One language's phrases.
    struct Archive: Equatable, Sendable {
        struct Intent: Equatable, Sendable {
            var name: String
            /// The entities and enums its phrases name, each with its first value.
            var variables: [Variable] = []
            var phrases: [String] = []
        }

        struct Variable: Equatable, Sendable {
            var name: String
            var value: String
        }

        var language: String
        var bundleIdentifier: String
        var intents: [Intent] = []
        var negativePhrases: [String] = []
    }

    var archives: [Archive]
    /// Languages of the phrases that Siri's resources aren't known for.
    package var unsupportedLanguages: [String]

    package init(ssuYAML: Data) throws {
        let document = try YAMLDecoder().decode(Document.self, from: ssuYAML)
        var languages: [String] = []
        for training in document.nlu.shortcuts.intents.flatMap(\.corpuses.training)
        where !languages.contains(training.locale) {
            languages.append(training.locale)
        }
        archives = languages.compactMap { language in
            SiriResources.byLanguage[language].map { Archive(document, language: language, resources: $0) }
        }
        unsupportedLanguages = languages.filter { SiriResources.byLanguage[$0] == nil }
    }

    /// Writes each language's archive into the bundle: in `<lang>.lproj/nlu.appintents` if
    /// the bundle has that folder, else in `Metadata.appintents/nlu`, as Xcode does.
    /// Returns the folders' paths inside the bundle.
    @discardableResult
    package func write(to bundle: URL, date: Date = Date()) throws -> [String] {
        let fileManager = FileManager.default
        return try archives.map { archive in
            let localized = fileManager.fileExists(
                atPath: bundle.appendingPathComponent("\(archive.language).lproj").path
            )
            let path = localized ? "\(archive.language).lproj/nlu.appintents" : "Metadata.appintents/nlu"
            let directory = bundle.appendingPathComponent(path, isDirectory: true)
            // The version file is named after the contents: don't leave an older one.
            try? fileManager.removeItem(at: directory)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let version = archive.version
            try archive.compressed(version: version, timestamp: UInt64(date.timeIntervalSince1970))
                .write(to: directory.appendingPathComponent("nlu.lzfse"))
            try Data([0]).write(to: directory.appendingPathComponent("\(version).version"))
            return path
        }
    }
}

// MARK: - root.ssu.yaml

private struct Document: Decodable {
    struct NLU: Decodable { var shortcuts: Shortcuts }

    struct Shortcuts: Decodable {
        var bundleIdentifier: String
        var intents: [Intent]
    }

    struct Intent: Decodable {
        struct Metadata: Decodable { var name: String }
        struct Corpuses: Decodable { var training: [Training] }
        var metadata: Metadata
        var corpuses: Corpuses
    }

    struct Training: Decodable {
        var locale: String
        var utterances: [String]
    }

    struct Variable: Decodable {
        var name: String
        var type: String
        var definitions: [Definition]
    }

    struct Definition: Decodable {
        var locale: String
        /// `nil` for a reference to one of Siri's own lists (`$ref`).
        var synonyms: [String]?

        enum CodingKeys: String, CodingKey {
            case locale
            case synonyms = "synomyms" // Xcode's spelling
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            locale = try container.decode(String.self, forKey: .locale)
            synonyms = try? container.decode([String].self, forKey: .synonyms)
        }
    }

    var nlu: NLU
    var variables: [Variable]
}

extension SiriPhrases.Archive {
    fileprivate init(_ document: Document, language: String, resources: SiriResources) {
        self.init(language: language, bundleIdentifier: document.nlu.shortcuts.bundleIdentifier)

        var values: [(name: String, isParameter: Bool, synonyms: [String])] = []
        for variable in document.variables {
            guard let synonyms = variable.definitions.first(where: { $0.locale == language })?.synonyms else { continue }
            values.append((variable.name, variable.type == "ssu/parameter", synonyms))
        }
        let prefix = "{${+prefix} }"
        /// The utterance with each value of its variables, without Siri's name.
        func spelledOut(_ utterance: String) -> [String] {
            var phrases = [utterance.hasPrefix(prefix) ? String(utterance.dropFirst(prefix.count)) : utterance]
            for (name, _, synonyms) in values {
                phrases = phrases.flatMap { phrase in
                    phrase.contains("${\(name)}")
                        ? synonyms.map { phrase.replacingOccurrences(of: "${\(name)}", with: $0) }
                        : [phrase]
                }
            }
            return phrases
        }
        func withSiri(_ phrases: [String]) -> [String] {
            ([""] + resources.prefixes.map { "\($0) " }).flatMap { siri in phrases.map { siri + $0 } }
        }

        for intent in document.nlu.shortcuts.intents {
            let utterances = intent.corpuses.training.filter { $0.locale == language }.flatMap(\.utterances)
            if intent.metadata.name == "+negative" {
                negativePhrases = withSiri(resources.negativePhrases.flatMap(spelledOut))
                continue
            }
            intents.append(Intent(
                name: intent.metadata.name,
                variables: values.compactMap { name, isParameter, synonyms in
                    guard isParameter, let first = synonyms.first,
                          utterances.contains(where: { $0.contains("${\(name)}") }) else { return nil }
                    return Variable(name: name, value: first)
                },
                phrases: utterances.flatMap { withSiri(spelledOut($0)) }
            ))
        }
    }

    // MARK: - nlu.lzfse

    /// Identifies the contents. Xcode's hashes something else, which also depends on the
    /// order it happens to list the parameters in, so its value isn't reproducible.
    var version: String {
        Insecure.MD5.hash(data: serialized(version: "", timestamp: 0))
            .map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }
            .joined()
    }

    /// The contents of `nlu.lzfse`.
    func compressed(version: String, timestamp: UInt64) -> Data {
        Data(LZFSE.encode(serialized(version: version, timestamp: timestamp)))
    }

    /// The FlatBuffer that Xcode compresses into `nlu.lzfse`.
    func serialized(version: String, timestamp: UInt64) -> [UInt8] {
        var builder = FlatBufferBuilder()
        func phrase(_ text: String) -> FlatBufferBuilder.Offset {
            let string = builder.string(text)
            let utterance = builder.table([.offset(string)])
            return builder.table([.uint8(1), .offset(utterance)])
        }

        let versionString = builder.string(version)
        let empty = builder.vector([])
        let format = builder.string("1.0")
        let metadata = builder.table([
            .offset(versionString), .uint64(timestamp), .offset(empty), .offset(format),
        ])
        let locale = builder.string(language)
        let bundle = builder.string(bundleIdentifier)
        var intentTables: [FlatBufferBuilder.Offset] = []
        for intent in intents {
            let name = builder.string(intent.name)
            var variables: [FlatBufferBuilder.Offset] = []
            for variable in intent.variables {
                let name = builder.string(variable.name)
                let value = builder.string(variable.value)
                variables.append(builder.table([.offset(name), .offset(value)]))
            }
            let variableVector = builder.vector(variables)
            let phrases = builder.vector(intent.phrases.map(phrase))
            intentTables.append(builder.table([.offset(name), .offset(variableVector), .offset(phrases)]))
        }
        let intentVector = builder.vector(intentTables)
        let negatives = builder.vector(negativePhrases.map(phrase))
        let app = builder.table([.offset(bundle), .offset(intentVector), .offset(negatives)])
        let apps = builder.vector([app])
        let shortcuts = builder.table([.absent, .offset(apps)])
        let contents = builder.vector([shortcuts])
        let root = builder.table([.uint16(1), .offset(metadata), .offset(locale), .offset(contents)])
        return builder.finish(root: root)
    }
}
