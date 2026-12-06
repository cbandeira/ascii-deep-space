// swift-tools-version:5.9
// Linux build of ASCII Reef (the macOS saver is still built with the Makefile).
// The scene code in Sources/AsciiReef is compiled as is, in one module with
// the Linux front end in Linux/App; Linux/simd stands in for Apple's simd.
import PackageDescription

let core = [
    "Core", "CellBuffer", "Seabed", "Fish", "Crab", "Jellyfish", "Anemone", "Habitat",
    "Reef", "Weed", "Kelp", "Clam", "Aquarium", "Forest", "Scene",
].map { "Sources/AsciiReef/\($0).swift" }

// everything else under the package root that the Linux build leaves alone
let macOnly = ["AsciiReefView", "Canvas", "Music", "Renderer", "Settings", "Stage"].map { "Sources/AsciiReef/\($0).swift" }
let notSources = macOnly + [
    "Tools", "docs", "Resources", "Linux/simd", "Linux/CSDL2", "Linux/README.md", "Linux/ascii-reef-idle",
    "Linux/ascii-reef-idle.service", "Linux/ascii-reef.desktop", "Linux/install.sh", "Linux/uninstall.sh",
    "CHANGELOG.md", "LICENSE", "Makefile", "README.md",
]

let package = Package(
    name: "AsciiReef",
    targets: [
        .target(name: "simd", path: "Linux/simd"),
        .systemLibrary(
            name: "CSDL2", path: "Linux/CSDL2",
            providers: [.apt(["libsdl2-dev", "libsdl2-ttf-dev"])]),
        .executableTarget(
            name: "ascii-reef",
            dependencies: ["simd", "CSDL2"],
            path: ".",
            exclude: notSources,
            sources: core + ["Linux/App"],
            swiftSettings: [
                // as in the Makefile: the exclusivity checks cost a quarter of the frame
                .unsafeFlags(["-enforce-exclusivity=unchecked"]),
            ]),
    ],
    swiftLanguageVersions: [.v5]
)
