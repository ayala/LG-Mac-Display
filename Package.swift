// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "LGMacDisplay",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "LGMacDisplay", targets: ["LGMacDisplay"])
    ],
    traits: [
        .default(enabledTraits: ["Updater", "SSH"]),
        .trait(name: "SSH"),
        .trait(name: "Updater")
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.0"),
        // SSH to a rooted TV. Pinned exactly: 0.12.1 moved its SSH transport to an unvetted
        // third-party fork (Wellz26/swift-nio-ssh); 0.12.0 still uses the Citadel author's own.
        .package(url: "https://github.com/orlandos-nl/Citadel", exact: "0.12.0")
    ],
    targets: [
        .executableTarget(
            name: "LGMacDisplay",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle", condition: .when(traits: ["Updater"])),
                .product(name: "Citadel", package: "Citadel", condition: .when(traits: ["SSH"]))
            ],
            path: "Sources/LGMacDisplay",
            exclude: ["Info.plist", "LGMacDisplay.entitlements"],
            resources: [.copy("Resources")],
            swiftSettings: [
                .define("LOCAL_ARYLIC_BUILD")
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks"
                ])
            ]
        ),
        .testTarget(
            name: "LGMacDisplayTests",
            dependencies: ["LGMacDisplay"],
            path: "Tests/LGMacDisplayTests",
            swiftSettings: [
                .define("LOCAL_ARYLIC_BUILD")
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@loader_path/../../.."
                ])
            ]
        )
    ]
)
