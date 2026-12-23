import Foundation
import XcodeProjects

// C, Objective-C, C++ and Objective-C++ sources of Xcode targets.
//
// SwiftPM doesn't allow Swift and C-family files in one target, so an Xcode target becomes a
// Swift target named after its module plus C-family targets next to it, all in the same
// product. They see each other the way they do in Xcode: Swift sees Objective-C through the
// bridging header, and Objective-C sees Swift through the generated `<Module>-Swift.h`, which
// SwiftPM writes for the Swift target and puts on the include path of the C-family targets
// that depend on it. Files whose language or per-file flags differ get a target of their own,
// as SwiftPM applies flags to whole targets.

extension XcodeProjectPlanner {

    /// C-family sources of a target that are compiled with the same flags.
    struct ClangGroup: Equatable {
        /// SwiftPM target name.
        var name: String
        /// C++ / Objective-C++ (as opposed to C / Objective-C / assembly).
        var isCXX: Bool
        /// The per-file flags of these files (Xcode's "Compiler Flags" column), if any.
        var fileFlags: String?
        var files: [URL]
    }

    enum SourceLanguage {
        case swift
        case c
        case cxx
    }

    static func language(of url: URL) -> SourceLanguage? {
        switch url.pathExtension {
        case "swift": .swift
        case "c", "m", "s", "S": .c
        case "cc", "cpp", "cxx", "c++", "mm", "M": .cxx
        default: nil
        }
    }

    /// Splits a target's C-family sources into SwiftPM targets. The first group takes the
    /// module's own name when the target has no Swift sources.
    static func clangGroups(
        moduleName: String,
        sources: [URL],
        compilerFlags: [URL: String],
        hasSwift: Bool
    ) -> [ClangGroup] {
        struct Key: Hashable {
            var isCXX: Bool
            var flags: String?
        }
        var order: [Key] = []
        var files: [Key: [URL]] = [:]
        for source in sources {
            let language = language(of: source)
            guard language == .c || language == .cxx else { continue }
            let flags = compilerFlags[source.standardizedFileURL]?.trimmingCharacters(in: .whitespaces)
            let key = Key(isCXX: language == .cxx, flags: flags?.isEmpty == false ? flags : nil)
            if files[key] == nil { order.append(key) }
            files[key, default: []].append(source)
        }
        // Files without their own flags first, C before C++.
        order.sort { lhs, rhs in
            if (lhs.flags == nil) != (rhs.flags == nil) { return lhs.flags == nil }
            if lhs.isCXX != rhs.isCXX { return !lhs.isCXX }
            return false
        }

        var counts: [Bool: Int] = [:]
        return order.enumerated().map { index, key in
            let name: String
            if index == 0 && !hasSwift {
                name = moduleName
            } else {
                let count = counts[key.isCXX, default: 0] + 1
                counts[key.isCXX] = count
                name = "\(moduleName)_\(key.isCXX ? "CXX" : "C")\(count > 1 ? "\(count)" : "")"
            }
            return ClangGroup(name: name, isCXX: key.isCXX, fileFlags: key.flags, files: files[key] ?? [])
        }
    }

    // MARK: - Flags

    // swiftlint:disable cyclomatic_complexity
    /// Compiler flags for a group of C-family files, from the target's build settings, as
    /// Xcode passes them to clang. They come after SwiftPM's own flags, so they win where
    /// both set something (optimization, ARC, modules).
    func clangFlags(for module: Module, group: ClangGroup) -> [String] {
        let settings = module.settings
        func enabled(_ key: String, default value: Bool = false) -> Bool {
            settings[key].map { $0 == "YES" } ?? value
        }
        var flags: [String] = []

        // Always passed by Xcode.
        flags += ["-fpascal-strings", "-fasm-blocks", "-fstrict-aliasing"]
        // SwiftPM defines these; Xcode only has what the project defines.
        flags += ["-USWIFT_PACKAGE", "-UDEBUG"]

        flags.append("-O\(settings["GCC_OPTIMIZATION_LEVEL"].flatMap { $0.isEmpty ? nil : $0 } ?? "s")")
        if enabled("GCC_GENERATE_DEBUGGING_SYMBOLS", default: true) {
            flags.append("-g")
        }

        // SwiftPM always turns ARC on; Xcode's default is off.
        if !enabled("CLANG_ENABLE_OBJC_ARC") {
            flags.append("-fno-objc-arc")
            if enabled("CLANG_ENABLE_OBJC_WEAK") { flags.append("-fobjc-weak") }
        }
        if !enabled("GCC_ENABLE_OBJC_EXCEPTIONS", default: true) {
            flags.append("-fno-objc-exceptions")
        }
        // SwiftPM enables modules for C and Objective-C but not for C++.
        if enabled("CLANG_ENABLE_MODULES") {
            if group.isCXX { flags += ["-fmodules", "-fcxx-modules"] }
        } else if !group.isCXX {
            flags.append("-fno-modules")
        }

        if group.isCXX {
            if let standard = Self.languageStandard(settings["CLANG_CXX_LANGUAGE_STANDARD"], cxx: true) {
                flags.append(standard)
            }
            if let library = settings["CLANG_CXX_LIBRARY"], library.hasPrefix("lib") {
                flags.append("-stdlib=\(library)")
            }
            if !enabled("GCC_ENABLE_CPP_EXCEPTIONS", default: true) { flags.append("-fno-exceptions") }
            if !enabled("GCC_ENABLE_CPP_RTTI", default: true) { flags.append("-fno-rtti") }
            if enabled("GCC_INLINES_ARE_PRIVATE_EXTERN") { flags.append("-fvisibility-inlines-hidden") }
        } else if let standard = Self.languageStandard(settings["GCC_C_LANGUAGE_STANDARD"], cxx: false) {
            flags.append(standard)
        }
        if enabled("GCC_SYMBOLS_PRIVATE_EXTERN") { flags.append("-fvisibility=hidden") }
        if enabled("GCC_NO_COMMON_BLOCKS") { flags.append("-fno-common") }

        flags += preprocessorFlags(for: module)
        flags += headerSearchFlags(for: module)
        if let swiftHeaderDirectory = swiftHeaderAliasDirectory(for: module) {
            flags.append("-I\(swiftHeaderDirectory.path)")
        }
        if let prefixHeader = module.path("GCC_PREFIX_HEADER") {
            flags += ["-include", prefixHeader.path]
        }

        let otherFlags = group.isCXX
            ? settings["OTHER_CPLUSPLUSFLAGS"] ?? settings["OTHER_CFLAGS"]
            : settings["OTHER_CFLAGS"]
        flags += Self.settingWords(otherFlags)
        if let fileFlags = group.fileFlags {
            flags += Self.words(fileFlags)
        }
        return flags
    }
    // swiftlint:enable cyclomatic_complexity

    /// `-D` flags, which Xcode also gives Swift's Clang importer.
    func preprocessorFlags(for module: Module) -> [String] {
        let settings = module.settings
        var flags: [String] = []
        if settings["ENABLE_STRICT_OBJC_MSGSEND"] == "YES" {
            flags.append("-DOBJC_OLD_DISPATCH_PROTOTYPES=0")
        }
        if settings["ENABLE_NS_ASSERTIONS"] == "NO" {
            flags.append("-DNS_BLOCK_ASSERTIONS=1")
        }
        for key in ["GCC_PREPROCESSOR_DEFINITIONS", "GCC_PREPROCESSOR_DEFINITIONS_NOT_USED_IN_PRECOMPS"] {
            flags += Self.settingWords(settings[key]).map { "-D\($0)" }
        }
        return flags
    }

    /// Header maps and search paths, which Xcode also gives Swift's Clang importer.
    func headerSearchFlags(for module: Module) -> [String] {
        var flags: [String] = []
        if let headerMap = headerMapFile(for: module) {
            flags += ["-iquote", headerMap.path, "-I\(headerMap.path)"]
        }
        let kinds: [(setting: String, flag: String)] = [
            ("USER_HEADER_SEARCH_PATHS", "-iquote"),
            ("HEADER_SEARCH_PATHS", "-I"),
            ("SYSTEM_HEADER_SEARCH_PATHS", "-isystem"),
            ("FRAMEWORK_SEARCH_PATHS", "-F"),
        ]
        if let directory = assetSymbolsHeaderDirectory(for: module) {
            flags.append("-I\(directory.path)")
        }
        for (setting, flag) in kinds {
            for path in searchPaths(module.settings[setting], root: module.target.sourceRoot) {
                flags += flag == "-iquote" || flag == "-isystem" ? [flag, path] : ["\(flag)\(path)"]
            }
        }
        return flags
    }

    /// The flags of `headerSearchFlags` and `preprocessorFlags`, for swiftc's Clang importer.
    /// Only for targets that use C-family code (a bridging header or C-family sources).
    func swiftClangImporterFlags(for module: Module) -> [String] {
        guard module.path("SWIFT_OBJC_BRIDGING_HEADER") != nil || !module.clangGroups.isEmpty else { return [] }
        let flags = preprocessorFlags(for: module) + headerSearchFlags(for: module)
        return flags.flatMap { ["-Xcc", $0] }
    }

    /// Paths of a search path setting: relative paths are relative to the project, and a
    /// trailing `/**` adds every folder below the path, as in Xcode.
    func searchPaths(_ value: String?, root: URL) -> [String] {
        var result: [String] = []
        for word in Self.settingWords(value) {
            var path = word
            var recursive = false
            if path.hasSuffix("/**") {
                path = String(path.dropLast(3))
                recursive = true
            } else if path == "**" {
                path = "."
                recursive = true
            }
            let url = URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
            result.append(url.path)
            guard recursive, let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            var directories: [String] = []
            for case let child as URL in enumerator
            where (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                // Like Xcode, don't enter bundles (frameworks, asset catalogs, ...).
                if ["framework", "xcframework", "bundle", "xcassets", "app", "appex", "xcodeproj"]
                    .contains(child.pathExtension.lowercased()) {
                    enumerator.skipDescendants()
                    continue
                }
                directories.append(child.standardizedFileURL.path)
            }
            result += directories.sorted()
        }
        return result
    }

    /// The words of a setting, without leftover references (`$(inherited)`, settings that
    /// only exist inside Xcode such as `$(BUILT_PRODUCTS_DIR)`).
    static func settingWords(_ value: String?) -> [String] {
        words(value ?? "").filter { !$0.isEmpty && !$0.contains("$(") && !$0.contains("${") }
    }

    /// `-std=` for Xcode's `GCC_C_LANGUAGE_STANDARD` / `CLANG_CXX_LANGUAGE_STANDARD`.
    static func languageStandard(_ value: String?, cxx: Bool) -> String? {
        guard var value, !value.isEmpty, value != "compiler-default" else { return nil }
        if value == "ansi" { return "-ansi" }
        if cxx { value = value.replacingOccurrences(of: "++0x", with: "++11") }
        return "-std=\(value)"
    }

    // MARK: - Generated files

    private var clangSupportDirectory: URL {
        outputDirectory.appendingPathComponent("Support/Clang")
    }

    /// Xcode's project header map, which lets `#import "Foo.h"` find `Foo.h` anywhere in the
    /// project.
    func headerMapFile(for module: Module) -> URL? {
        guard !module.target.headers.isEmpty else { return nil }
        return clangSupportDirectory.appendingPathComponent("\(module.name)-project-headers.hmap")
    }

    /// The name Objective-C code imports Swift by, when it isn't SwiftPM's `<Module>-Swift.h`.
    func swiftHeaderAliasDirectory(for module: Module) -> URL? {
        guard module.hasSwift, let name = swiftHeaderName(for: module), name != "\(module.name)-Swift.h" else { return nil }
        return clangSupportDirectory.appendingPathComponent("\(module.name)-swift-header")
    }

    func swiftHeaderName(for module: Module) -> String? {
        guard let name = module.settings["SWIFT_OBJC_INTERFACE_HEADER_NAME"], !name.isEmpty, !name.contains("$(")
        else { return nil }
        return name
    }

    func writeClangSupportFiles(for module: Module) throws {
        guard module.hasClangCode else { return }
        try FileManager.default.createDirectory(at: clangSupportDirectory, withIntermediateDirectories: true)
        if let url = headerMapFile(for: module) {
            try HeaderMap(headers: module.target.headers).data().write(to: url)
        }
        if let directory = swiftHeaderAliasDirectory(for: module), let name = swiftHeaderName(for: module) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("#import \"\(module.name)-Swift.h\"\n".utf8).write(to: directory.appendingPathComponent(name))
        }
    }
}

/// A Clang header map (`.hmap`), the file Xcode uses to find a project's headers by name.
/// Format: clang/include/clang/Lex/HeaderMapTypes.h.
struct HeaderMap {
    /// Header name (as written in `#include`) and the file it refers to.
    var entries: [(key: String, path: URL)]

    /// Maps each header's file name to it. The first header with a name wins.
    init(headers: [URL]) {
        var seen: Set<String> = []
        entries = []
        for header in headers where seen.insert(header.lastPathComponent.lowercased()).inserted {
            entries.append((header.lastPathComponent, header))
        }
    }

    static func hash(_ key: String) -> UInt32 {
        key.utf8.reduce(UInt32(0)) { result, byte in
            let lower = (byte >= 0x41 && byte <= 0x5A) ? byte + 0x20 : byte
            return result &+ UInt32(lower) &* 13
        }
    }

    func data() -> Data {
        var bucketCount = 8
        while bucketCount < entries.count * 2 { bucketCount *= 2 }

        // Offset 0 of the string table means "no string", so it starts with a NUL byte.
        var strings = Data([0])
        var offsets: [String: UInt32] = [:]
        func string(_ value: String) -> UInt32 {
            if let offset = offsets[value] { return offset }
            let offset = UInt32(strings.count)
            strings.append(contentsOf: Array(value.utf8) + [0])
            offsets[value] = offset
            return offset
        }

        var buckets = [(key: UInt32, prefix: UInt32, suffix: UInt32)](repeating: (0, 0, 0), count: bucketCount)
        var maxValueLength = 0
        for entry in entries {
            let directory = entry.path.deletingLastPathComponent().path
            let prefix = directory.hasSuffix("/") ? directory : directory + "/"
            let suffix = entry.path.lastPathComponent
            maxValueLength = max(maxValueLength, prefix.utf8.count + suffix.utf8.count)
            var index = Int(Self.hash(entry.key) & UInt32(bucketCount - 1))
            while buckets[index].key != 0 { index = (index + 1) & (bucketCount - 1) }
            buckets[index] = (string(entry.key), string(prefix), string(suffix))
        }

        var data = Data()
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append32(0x686D_6170) // 'hmap'
        append16(1) // version
        append16(0) // reserved
        append32(UInt32(24 + 12 * bucketCount)) // strings offset
        append32(UInt32(entries.count))
        append32(UInt32(bucketCount))
        append32(UInt32(maxValueLength))
        for bucket in buckets {
            append32(bucket.key)
            append32(bucket.prefix)
            append32(bucket.suffix)
        }
        data.append(strings)
        return data
    }
}
