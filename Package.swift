// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StikJIT",
    platforms: [.iOS("17.4"), .tvOS("17.4")],
    products: [.library(name: "StikCore", type: .static, targets: ["StikCore"])],
    targets: [
        .binaryTarget(name: "idevice", path: "idevice.xcframework"),
        .target(name: "StikJITIOKit", path: "iokit", publicHeadersPath: "."),
        .target(
            name: "StikCore",
            dependencies: ["idevice", .target(name: "StikJITIOKit", condition: .when(platforms: [.iOS]))],
            path: ".",
            exclude: ["Sources", "Tests", "project.yml", "README.md", "INTEGRATION.md", "LICENSE",
                      "iokit", "idevice.xcframework"],
            sources: ["StikCore", "PackageSupport"],
            resources: [.copy("Scripts/legacy.js"), .copy("Scripts/universal.js")],
            linkerSettings: [
                .linkedFramework("IOKit", .when(platforms: [.iOS])),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("Network"),
                .linkedFramework("Security"),
                .linkedFramework("CFNetwork"),
                .linkedFramework("SystemConfiguration")
            ]
        )
    ]
)
