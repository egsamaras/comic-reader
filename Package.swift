// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ComicReader",
    platforms: [.macOS("27.0")],
    products: [.library(name: "ComicCore", targets: ["ComicCore"])],
    targets: [
        // libarchive 3.8.12 and the decoding half of liblzma 5.8.5: only the files needed to read RAR, 7-Zip and ZIP, unchanged.
        .target(name: "CLZMA", exclude: ["COPYING.0BSD"],
                cSettings: [.define("HAVE_CONFIG_H"), .unsafeFlags(["-w"])] + ["", "/shared", "/common", "/check", "/lz", "/rangecoder", "/lzma", "/delta", "/simple"].map { .headerSearchPath("liblzma" + $0) }),
        .target(name: "CArchive", dependencies: ["CLZMA"], exclude: ["libarchive/COPYING"], cSettings: [.define("HAVE_CONFIG_H"), .unsafeFlags(["-w"]), .headerSearchPath("libarchive")],
                linkerSettings: [.linkedLibrary("z"), .linkedLibrary("bz2"), .linkedLibrary("iconv")]),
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
