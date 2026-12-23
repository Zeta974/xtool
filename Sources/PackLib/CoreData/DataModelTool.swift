import Foundation

/// Xcode's `momc` command line, as SwiftBuild runs it: compiles a Core Data model into the
/// product, or with `--action generate` writes the classes of its entities (with `--dry-run`
/// only listing them), with the converter path's compiler and generator.
package struct DataModelTool: Sendable {
    package struct Result: Sendable {
        package var output = ""
        package var warnings: [String] = []
    }

    private var arguments: [String]
    private var source: URL
    private var output: URL

    package init(arguments: [String], workingDirectory: URL) throws {
        // momc [options] <model> <output directory>
        guard arguments.count >= 2 else {
            throw CoreDataModelError("momc: missing the model or the output directory")
        }
        func url(_ path: String) -> URL {
            URL(fileURLWithPath: path, relativeTo: workingDirectory).standardizedFileURL
        }
        self.arguments = arguments
        self.source = url(arguments[arguments.count - 2])
        self.output = url(arguments[arguments.count - 1])
    }

    package func run() throws -> Result {
        option("--action") == "generate" ? try generate(dryRun: arguments.contains("--dry-run")) : try compile()
    }

    private func option(_ name: String) -> String? {
        arguments.firstIndex(of: name).flatMap { index in
            index + 1 < arguments.endIndex ? arguments[index + 1] : nil
        }
    }

    private func compile() throws -> Result {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var result = Result()
        try CoreDataModelCompiler(module: option("--module")).compileModel(at: source, into: output) { result.warnings.append($0) }
        return result
    }

    private func generate(dryRun: Bool) throws -> Result {
        let model: CoreDataModel
        if source.pathExtension == "xcdatamodeld" {
            let bundle = try CoreDataModelBundle(url: source)
            model = try bundle.model(bundle.currentVersion)
        } else {
            model = try CoreDataModel(contentsOf: source)
        }
        let name = source.deletingPathExtension().lastPathComponent
        let files = CoreDataCodegen(model: model, modelName: name).files()
        var result = Result()
        result.output = files.map { output.appendingPathComponent($0.name).path + "\n" }.joined()
        guard !dryRun, !files.isEmpty else { return result }
        if let language = model.attributes["sourceLanguage"], language != "Swift" {
            result.warnings.append("""
            \(source.lastPathComponent) asks for \(language) classes, which xtool can't generate yet; \
            it gets Swift classes instead
            """)
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for file in files {
            try Data(file.contents.utf8).write(to: output.appendingPathComponent(file.name))
        }
        return result
    }
}
