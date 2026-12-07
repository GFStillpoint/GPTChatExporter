// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "ExporterKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ConversationCore", targets: ["ConversationCore"]),
        .library(name: "ArchiveSource", targets: ["ArchiveSource"]),
        .library(name: "ExportEngine", targets: ["ExportEngine"])
    ],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.19")],
    targets: [
        .target(name: "ConversationCore"),
        .target(name: "ArchiveSource", dependencies: ["ConversationCore", "ZIPFoundation"]),
        .target(name: "ExportEngine", dependencies: ["ConversationCore", "ZIPFoundation"]),
        .testTarget(name: "ExporterTests", dependencies: ["ConversationCore", "ArchiveSource", "ExportEngine"])
    ]
)
