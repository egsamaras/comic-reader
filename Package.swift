// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ComicReader",
    platforms: [.macOS("27.0")],
    targets: [
        // Declarations for the libarchive that ships with macOS (the SDK has the library but no headers).
        .target(name: "CArchive", linkerSettings: [.linkedLibrary("archive"), .linkedLibrary("z")]),
        // All logic, no interface.
        .target(name: "ComicCore", dependencies: ["CArchive"]),
        // Generates test comics. Used by the tests and comictool, never by the app.
        .target(name: "ComicFixtures", dependencies: ["CArchive"]),
        .executableTarget(name: "ComicReader", dependencies: ["ComicCore"]),
        // Finder thumbnails and space-bar preview. Built once, packed as two extensions; macOS starts it, so it has no main.
        .executableTarget(name: "ComicQuickLook", dependencies: ["ComicCore"], swiftSettings: [.unsafeFlags(["-parse-as-library", "-application-extension"])],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]),
        .executableTarget(name: "comictool", dependencies: ["ComicCore", "ComicFixtures"]),
        .testTarget(name: "ComicCoreTests", dependencies: ["ComicCore", "ComicFixtures"]),
        .testTarget(name: "ReaderTests", dependencies: ["ComicReader", "ComicCore", "ComicFixtures"]),
    ]
)
