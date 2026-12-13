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
        .executable(
            name: "mtp-probe-cli",
            targets: ["MTPProbeCLI"]
        )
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
        )
    ]
)
