// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Note",
    platforms: [.iOS(.v17)],
    products: [.library(name: "Note", targets: ["Note"])],
    targets: [.target(name: "Note", resources: [.process("note.txt")])]
)
