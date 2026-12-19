// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "RetroKit",
    platforms: [.tvOS(.v17), .macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "RetroKit", targets: ["RetroKit"]),
        .library(name: "CRetroHost", targets: ["CRetroHost"]),
    ],
    dependencies: [
        // LGPL-2.1. Its product is a dynamic library, which is what its licence asks for.
        .package(url: "https://github.com/amosavian/AMSMB2.git", exact: "4.0.3"),
    ],
    targets: [
        // The libretro host: plain C, so the same code runs the cores on tvOS, macOS and Linux.
        .target(name: "CRetroHost"),
        // The LZMA SDK's 7z decoder (public domain) and a small wrapper for archives held in memory.
        .target(name: "CSevenZip", exclude: ["lzma/README.md"]),
        .target(name: "RetroKit", dependencies: ["CRetroHost", "CSevenZip", .product(name: "AMSMB2", package: "AMSMB2")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "RetroKitTests", dependencies: ["RetroKit", "CRetroHost"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
