// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RPMUpload",
    // macOS is listed so the upload rules and the engine can be tested with `swift test`, without a
    // simulator. There is no tvOS: RPMMedia, which makes the copy that is uploaded, has none.
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "RPMUpload", targets: ["RPMUpload"])],
    dependencies: [
        .package(path: "../RPMKit"),
        .package(path: "../RPMLibrary"),
        .package(path: "../RPMMedia"),
    ],
    targets: [
        .target(
            name: "RPMUpload",
            dependencies: ["RPMKit", "RPMLibrary", "RPMMedia"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "RPMUploadTests",
            dependencies: ["RPMUpload", "RPMKit", "RPMLibrary", "RPMMedia"],
            // Fixtures: audio files for the whole sequence. TagFixtures: files with known tags, and what
            // the web's tag reader makes of them.
            resources: [.copy("Fixtures"), .copy("TagFixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
