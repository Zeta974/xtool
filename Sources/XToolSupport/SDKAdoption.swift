import Foundation

extension SDKBuilder {
    /// Makes an SDK built on another machine (a `.xtoolsdk` from `xtool sdk build`) work on
    /// this one, the way an SDK built here would.
    ///
    /// - SwiftPM only offers an SDK to the host triples its `info.json` lists, and an SDK
    ///   built by another xtool may not list Android's.
    /// - The `ld64.lld` trampoline names its shell, and Android has no `/bin/sh`.
    ///
    /// Returns warnings to show (e.g. a toolset built for another CPU).
    static func adoptForThisHost(_ bundle: URL) throws -> [String] {
        try addHostTriples(to: bundle.appendingPathComponent("info.json"))

        var warnings: [String] = []
        let bin = bundle.appendingPathComponent("toolset/bin")
        let original = bin.appendingPathComponent("orig/ld64.lld")
        guard FileManager.default.fileExists(atPath: original.path) else { return warnings }

        let trampoline = bin.appendingPathComponent("ld64.lld")
        if (try? String(contentsOf: trampoline, encoding: .utf8)) != ld64Trampoline {
            try ld64Trampoline.write(to: trampoline, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trampoline.path)
        }

        if let machine = elfMachine(of: original), let host = hostELFMachine, machine != host {
            warnings.append("""
            This SDK's toolset is built for another CPU than this machine's, so linking will fail. \
            Build the SDK again with `xtool sdk build <Xcode.xip> <dir> --arch \(hostArchName)`.
            """)
        }
        return warnings
    }

    private static func addHostTriples(to infoJSON: URL) throws {
        let hostTriples = try JSONDecoder().decode([String].self, from: Data(hostTriplesJSON.utf8))
        let data = try Data(contentsOf: infoJSON)
        guard var info = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var artifacts = info["artifacts"] as? [String: Any],
              var darwin = artifacts["darwin"] as? [String: Any],
              var variants = darwin["variants"] as? [[String: Any]]
        else { return }

        var changed = false
        for index in variants.indices {
            var triples = variants[index]["supportedTriples"] as? [String] ?? []
            for triple in hostTriples where !triples.contains(triple) {
                triples.append(triple)
                changed = true
            }
            variants[index]["supportedTriples"] = triples
        }
        guard changed else { return }

        darwin["variants"] = variants
        artifacts["darwin"] = darwin
        info["artifacts"] = artifacts
        let out = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: infoJSON, options: .atomic)
    }

    /// `e_machine` of an ELF file: 0xB7 for AArch64, 0x3E for x86_64.
    private static func elfMachine(of file: URL) -> UInt16? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 20), header.count == 20,
              header.prefix(4) == Data([0x7F, 0x45, 0x4C, 0x46])
        else { return nil }
        return UInt16(header[18]) | UInt16(header[19]) << 8
    }

    private static var hostELFMachine: UInt16? {
        #if arch(arm64)
        0xB7
        #elseif arch(x86_64)
        0x3E
        #else
        nil
        #endif
    }

    private static var hostArchName: String {
        #if arch(x86_64)
        "x86_64"
        #else
        "arm64"
        #endif
    }
}
