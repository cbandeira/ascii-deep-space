// swift-tools-version:5.9
// ASCII Deep Space: a space screen saver drawn in text characters, for Linux.
// Sources/simd stands in for the few Apple simd functions the engine uses.
import PackageDescription

let package = Package(
    name: "AsciiDeepSpace",
    targets: [
        .target(name: "simd"),
        .systemLibrary(name: "CSDL2", providers: [.apt(["libsdl2-dev", "libsdl2-ttf-dev"])]),
        .executableTarget(
            name: "ascii-deep-space",
            dependencies: ["simd", "CSDL2"],
            path: "Sources/DeepSpace",
            swiftSettings: [
                // the scene has one owner; the runtime's exclusivity checks only cost time
                .unsafeFlags(["-enforce-exclusivity=unchecked"]),
            ]),
        .executableTarget(name: "space-music", path: "Music"),
    ],
    swiftLanguageVersions: [.v5]
)
