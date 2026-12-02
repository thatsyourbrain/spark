// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Spark",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Spark",
            path: "Sources/Spark",
            linkerSettings: [.linkedFramework("Carbon")]
        )
    ]
)
