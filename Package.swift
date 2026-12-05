// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "rota",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "RotaApp", targets: ["RotaApp"])
    ],
    dependencies: [
        // App updates, as in Claude Desktop Baton. Pinned; scripts/build-app.sh embeds and signs the framework.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .target(
            name: "RotaCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "RotaApp",
            dependencies: ["RotaCore", .product(name: "Sparkle", package: "Sparkle")],
            // Finds Sparkle.framework in the app bundle's Contents/Frameworks, also when run through the ~/.local/bin link.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "RotaCoreTests",
            dependencies: ["RotaCore"]
        ),
    ]
)
