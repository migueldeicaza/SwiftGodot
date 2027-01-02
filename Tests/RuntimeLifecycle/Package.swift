// swift-tools-version: 6.3

import PackageDescription

let fixtureNames = [
    "LifecycleDefaultExtension",
    "LifecycleExtensionA",
    "LifecycleExtensionB",
    "LifecycleModuleExtension",
    "LifecycleLateExtension",
    "LifecycleShutdownExtension",
]

// Set this variable to build the fixtures with the runtime's multi-process mode.
let multiProcess = Context.environment["LIFECYCLE_MULTI_PROCESS"] != nil

let package = Package(
    name: "RuntimeLifecycle",
    platforms: [.macOS(.v14)],
    products: fixtureNames.map {
        .library(name: $0, type: .dynamic, targets: [$0])
    },
    dependencies: [.package(name: "SwiftGodot", path: "../..", traits: multiProcess ? ["with_multi_process"] : [.defaults])],
    targets: fixtureNames.map {
        .target(
            name: $0,
            dependencies: [.product(name: "SwiftGodot", package: "SwiftGodot")],
            path: $0,
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    }
)
