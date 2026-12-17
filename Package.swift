// swift-tools-version: 6.0
// 6.0 on purpose: nothing here needs newer, and another app that pins this
// package reads the manifest with its own toolchain.
import PackageDescription

// ChorusEngine is Chorus's WebKit layer, shared with other apps. Chorus builds
// it as a local package (see project.yml); another app depends on this repo by
// URL and pins a release tag with `exact:`. See docs/internal/ENGINE.md.
let package = Package(
    name: "ChorusEngine",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ChorusEngine", targets: ["ChorusEngine"]),
    ],
    targets: [
        .target(
            name: "ChorusEngine",
            path: "ChorusEngine/Sources/ChorusEngine",
            resources: [
                .copy("Resources/hagezi-light.json"),
                .copy("Resources/fanboy-annoyance.json"),
                .copy("Resources/darkreader.js"),
                .copy("Resources/THIRD_PARTY_NOTICES.md"),
                .copy("Resources/licenses"),
                // The few strings the engine shows, one folder per language.
                // Plain .strings, which every SwiftPM version can build.
                .process("Resources/en.lproj"),
                .process("Resources/zh-Hant.lproj"),
            ]
        ),
        .testTarget(
            name: "ChorusEngineTests",
            dependencies: ["ChorusEngine"],
            path: "ChorusEngine/Tests/ChorusEngineTests"
        ),
    ]
)
