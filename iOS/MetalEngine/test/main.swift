// Gets Apple's Metal toolchain as the app does, for this Mac.
//
// usage: get-toolchain <Xcode build> <archive> <iPhone folder> <Mac folder>
import CryptoKit
import Foundation

func time<Result>(_ title: String, _ work: () throws -> Result) rethrows -> Result {
    let start = Date()
    defer { print("\(title): \(String(format: "%.1f", Date().timeIntervalSince(start))) s") }
    return try work()
}

setlinebuf(stdout)
let arguments = CommandLine.arguments
let (xcodeBuild, archive) = (arguments[1], URL(fileURLWithPath: arguments[2]))
let index = try await URLSession.shared.data(from: MetalToolchainCatalog.index).0
let builds = try MetalToolchainCatalog.builds(forXcode: xcodeBuild, index: index)
print("Toolchains for \(xcodeBuild): \(builds)")
let answer = try await URLSession.shared.data(for: MetalToolchainCatalog.request(forBuild: builds[0])).0
guard let asset = try MetalToolchainCatalog.asset(build: builds[0], answer: answer) else { fatalError("no asset") }
print("Downloading \(asset.url), \(asset.downloadSize) bytes")
let download = try await URLSession.shared.download(from: asset.url).0
try FileManager.default.moveItem(at: download, to: archive)
let digest = try time("Checksum") { SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe)) }
guard Data(digest) == asset.checksum else { fatalError("wrong checksum") }

let image = archive.appendingPathExtension("dmg")
try time("Open the archive") {
    try MetalToolchainArchive.extractImage(from: archive, key: asset.key, to: image, decompressor: .system)
}
for (folder, target) in [(arguments[3], DeviceProgram.Target.iPhone), (arguments[4], .intelMac)] {
    try time("Read the disk image") {
        try DeviceMetalToolchain.install(
            image: image, folder: URL(fileURLWithPath: folder), target: target, decompressor: .system
        )
    }
}
