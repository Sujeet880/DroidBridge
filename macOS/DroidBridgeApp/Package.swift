// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DroidBridgeApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "DroidBridge",
            targets: ["DroidBridgeApp"]
        )
    ],
    dependencies: [
        .package(path: "../DroidBridgeCore")
    ],
    targets: [
        .executableTarget(
            name: "DroidBridgeApp",
            dependencies: [
                .product(name: "DroidBridgeTransfer", package: "DroidBridgeCore"),
                .product(name: "DroidBridgeWiFi", package: "DroidBridgeCore")
            ],
            path: "Sources/DroidBridgeApp",
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("IOKit"),
                .linkedFramework("Network"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "DroidBridgeAppTests",
            dependencies: ["DroidBridgeApp"],
            path: "Tests/DroidBridgeAppTests",
            swiftSettings: [
                .unsafeFlags(["-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
                ])
            ]
        )
    ]
)
