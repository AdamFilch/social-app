// swift-tools-version: 6.2
import Foundation
import PackageDescription

let strictWarnings: [SwiftSetting] = ProcessInfo.processInfo.environment["BUTTERCUP_WERROR"] == "1" ? [.treatAllWarnings(as: .error)] : []

let package = Package(
    name: "ButtercupKit",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "ButtercupKit", targets: ["ButtercupKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/supabase/supabase-swift", from: "2.55.0"),
        .package(url: "https://github.com/livekit/client-sdk-swift", from: "2.18.0"),
    ],
    targets: [
        .target(
            name: "ButtercupKit",
            dependencies: [
                .product(name: "Supabase", package: "supabase-swift"),
                .product(name: "LiveKit", package: "client-sdk-swift"),
            ],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "ButtercupKitTests",
            dependencies: ["ButtercupKit"],
            swiftSettings: strictWarnings
        ),
    ]
)
