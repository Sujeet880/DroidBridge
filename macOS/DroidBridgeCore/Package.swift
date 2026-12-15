// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DroidBridgeCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DroidBridgeTransfer",
            targets: ["DroidBridgeTransfer"]
        ),
        .library(
            name: "DroidBridgeWiFi",
            targets: ["DroidBridgeWiFi"]
        ),
        .executable(
            name: "mtp-probe-cli",
            targets: ["MTPProbeCLI"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.70.0"),
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.5.0")
    ],
    targets: [
        .target(
            name: "CMTPBridge",
            path: "Sources/CMTPBridge",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-I/opt/homebrew/opt/libmtp/include"])
            ],
            linkerSettings: [
                .unsafeFlags(["-L/opt/homebrew/opt/libmtp/lib"]),
                .linkedLibrary("mtp"),
                .linkedFramework("IOKit")
            ]
        ),
        .target(
            name: "DroidBridgeTransfer",
            dependencies: ["CMTPBridge"],
            path: "Sources/DroidBridgeTransfer"
        ),
        .target(
            name: "DroidBridgeWiFi",
            dependencies: [
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "X509", package: "swift-certificates")
            ],
            path: "Sources/DroidBridgeWiFi",
            linkerSettings: [
                .linkedFramework("Network"),
                .linkedFramework("Security"),
                .linkedFramework("CryptoKit")
            ]
        ),
        .executableTarget(
            name: "MTPProbeCLI",
            dependencies: ["DroidBridgeTransfer"],
            path: "Sources/MTPProbeCLI"
        ),
        .testTarget(
            name: "DroidBridgeTransferTests",
            dependencies: ["DroidBridgeTransfer"],
            path: "Tests/DroidBridgeTransferTests",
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
        ),
        .testTarget(
            name: "DroidBridgeWiFiTests",
            dependencies: ["DroidBridgeWiFi"],
            path: "Tests/DroidBridgeWiFiTests",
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
