// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SAPCore",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
    ],
    products: [
        .library(name: "SAPCore", targets: ["SAPCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/Lakr233/openssl-spm.git", from: "4.0.1"),
    ],
    targets: [
        .target(
            name: "CSAPCore",
            publicHeadersPath: "include"
        ),
        .target(
            name: "SAPCore",
            dependencies: [
                "CSAPCore",
                .product(name: "OpenSSL", package: "openssl-spm"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "SAPCoreTests",
            dependencies: ["SAPCore"]
        ),
    ]
)
