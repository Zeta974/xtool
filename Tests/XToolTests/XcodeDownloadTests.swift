import Foundation
import Testing
@testable import XToolSupport

@Test func xcodeDownloadLink() {
    #expect(XcodeDownload.url(forXcode: "26.3").absoluteString
        == "https://download.developer.apple.com/Developer_Tools/Xcode_26.3/Xcode_26.3.xip")
}

@Test func recognizesFinishedXcodeDownloads() {
    #expect(XcodeDownload.isDownload("Xcode_26.3.xip", ofXcode: "26.3"))
    #expect(XcodeDownload.isDownload("Xcode_26.3 (1).xip", ofXcode: "26.3"))
    #expect(XcodeDownload.isDownload("Xcode_26.3-1.xip", ofXcode: "26.3"))
    #expect(!XcodeDownload.isDownload("Xcode_26.3.1.xip", ofXcode: "26.3"))
    #expect(!XcodeDownload.isDownload("Xcode_26.3.xip.crdownload", ofXcode: "26.3"))
    #expect(!XcodeDownload.isDownload("Xcode_26.2.xip", ofXcode: "26.3"))
}

@Test func waitsForACompleteDownload() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("xcode-download-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try Data("partial".utf8).write(to: directory.appendingPathComponent("Xcode_26.3.xip.crdownload"))

    let waiter = Task { try await XcodeDownload.waitForDownload(ofXcode: "26.3", in: directory) }
    try await Task.sleep(for: .seconds(4))
    try FileManager.default.moveItem(
        at: directory.appendingPathComponent("Xcode_26.3.xip.crdownload"),
        to: directory.appendingPathComponent("Xcode_26.3.xip")
    )
    let found = try await waiter.value
    #expect(found.lastPathComponent == "Xcode_26.3.xip")
}
