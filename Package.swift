// swift-tools-version: 5.9
// SwiftPM manifest so the same sources can be built on Windows/Linux via xtool (no Mac required).
// XcodeGen (project.yml) remains the primary iOS build definition; do not remove project.yml.

import PackageDescription

let package = Package(
    name: "DamengBox",
    platforms: [
        .iOS(.v15)
    ],
    products: [
        .executable(name: "DamengBox", targets: ["DamengBox"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.19")
    ],
    targets: [
        .executableTarget(
            name: "DamengBox",
            dependencies: [
                .product(name: "ZIPFoundation", package: "ZIPFoundation")
            ],
            path: "DamengBox",
            exclude: [
                "Info.plist",
                "Assets.xcassets"
            ],
            resources: [
                .copy("BuiltInApps")
            ]
        )
    ]
)
