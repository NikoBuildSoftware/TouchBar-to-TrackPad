// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TouchBarPad",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "TouchBarPad", targets: ["TouchBarPad"])
    ],
    targets: [
        .target(
            name: "CTouchBarBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        ),
        .target(
            name: "PadCore"
        ),
        .executableTarget(
            name: "TouchBarPad",
            dependencies: ["PadCore", "CTouchBarBridge"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "PadCoreTests",
            dependencies: ["PadCore"]
        )
    ]
)
