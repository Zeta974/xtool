import Foundation

extension XcodeBuildGraph {
    /// Reads the `.xcscheme` files in `directories`. Only what xtool needs is kept: the
    /// target the scheme runs and the targets it builds for running.
    static func readSchemes(in directories: [URL]) -> [Scheme] {
        var schemes: [Scheme] = []
        var seen: Set<String> = []
        for directory in directories {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            )) ?? []
            for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "xcscheme" {
                let name = file.deletingPathExtension().lastPathComponent
                guard seen.insert(name).inserted,
                      let contents = try? String(contentsOf: file, encoding: .utf8)
                else { continue }
                schemes.append(parseScheme(named: name, contents: contents))
            }
        }
        return schemes
    }

    static func parseScheme(named name: String, contents: String) -> Scheme {
        var buildTargets: [String] = []
        for entry in elements(named: "BuildActionEntry", in: contents[...]) {
            let forRunning = attribute("buildForRunning", in: entry.opening) ?? "YES"
            guard forRunning == "YES",
                  let target = attribute("BlueprintName", in: entry.body)
            else { continue }
            buildTargets.append(target)
        }
        let launch = elements(named: "LaunchAction", in: contents[...]).first
        let runnable = launch.flatMap { elements(named: "BuildableProductRunnable", in: $0.body).first }
        let runTarget = runnable.flatMap { attribute("BlueprintName", in: $0.body) }
        return Scheme(name: name, runTarget: runTarget, buildTargets: buildTargets)
    }

    /// Finds `<name ...> ... </name>` elements. The scheme format is simple, regular XML, so
    /// a scan is enough and avoids depending on an XML parser.
    private static func elements(named name: String, in xml: Substring) -> [(opening: Substring, body: Substring)] {
        var result: [(Substring, Substring)] = []
        var rest = xml
        while let start = rest.range(of: "<\(name)") {
            guard let openEnd = rest[start.upperBound...].firstIndex(of: ">") else { break }
            let opening = rest[start.lowerBound...openEnd]
            if opening.hasSuffix("/>") {
                result.append((opening, opening))
                rest = rest[rest.index(after: openEnd)...]
                continue
            }
            let afterOpen = rest.index(after: openEnd)
            let close = rest[afterOpen...].range(of: "</\(name)>")
            let body = rest[afterOpen..<(close?.lowerBound ?? rest.endIndex)]
            result.append((opening, body))
            rest = rest[(close?.upperBound ?? rest.endIndex)...]
        }
        return result
    }

    private static func attribute(_ name: String, in xml: Substring) -> String? {
        var rest = xml
        while let range = rest.range(of: name) {
            rest = rest[range.upperBound...]
            let trimmed = rest.drop { $0 == " " || $0 == "\n" || $0 == "\t" }
            guard trimmed.first == "=" else { continue }
            let afterEquals = trimmed.dropFirst().drop { $0 == " " || $0 == "\n" || $0 == "\t" }
            guard afterEquals.first == "\"" else { continue }
            let value = afterEquals.dropFirst().prefix { $0 != "\"" }
            return String(value)
        }
        return nil
    }
}
