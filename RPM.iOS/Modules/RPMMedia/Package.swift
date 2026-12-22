// swift-tools-version: 6.0
import Foundation
import PackageDescription

// RPMMediaC is FFmpeg, Chromaprint and rpm's media module (native/), built into one static library per
// platform by scripts/build-ios-media.sh. A local build in Binary/ is used when it is there, so a change
// to the C files can be tested before it is released; otherwise the released build is downloaded.
// SwiftPM caches the result of this file, so after Binary/ appears or goes away, run
// `swift test --manifest-cache none` once, or it keeps the choice it made before.
//
// A new release goes under a new tag (media-2, media-3, ...) with the zip that
// `scripts/build-ios-media.sh --release` writes. Change the URL and the checksum it prints together.
let localBuild = Context.packageDirectory + "/Binary/RPMMediaC.xcframework"
let mediaC: Target = FileManager.default.fileExists(atPath: localBuild)
    ? .binaryTarget(name: "RPMMediaC", path: "Binary/RPMMediaC.xcframework")
    : .binaryTarget(
        name: "RPMMediaC",
        url: "https://github.com/rpmrpmrpm/rpm-apple/releases/download/media-1/RPMMediaC.xcframework.zip",
        checksum: "0b2519419f0e6b62762b45e68dcbb0d77b34e0a3fcd195f89cde95ff7a9da6e3"
    )

let package = Package(
    name: "RPMMedia",
    // macOS is listed so the module can be tested with `swift test`, without a simulator.
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "RPMMedia", targets: ["RPMMedia"])],
    targets: [
        mediaC,
        .target(
            name: "RPMMedia",
            dependencies: ["RPMMediaC"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            // Chromaprint is C++, and FFmpeg reads compressed MP4 headers with zlib.
            linkerSettings: [.linkedLibrary("c++"), .linkedLibrary("z")]
        ),
        .testTarget(
            name: "RPMMediaTests",
            dependencies: ["RPMMedia"],
            // Small audio files and what the desktop app's own tools make of them, written by
            // scripts/make_media_fixtures.py in the rpm repo and copied here by scripts/sync_media.py.
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
