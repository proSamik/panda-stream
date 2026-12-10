// swift-tools-version: 6.0
//
//  Package.swift
//  StudioKit
//
//  Shared code for StudioSender (macOS) and StudioDesk (iPadOS).
//  The wire protocol lives ONLY here, so the two apps cannot drift apart.
//

import PackageDescription

let package = Package(
    name: "StudioKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "StudioClock", targets: ["StudioClock"]),
        .library(name: "StudioProtocol", targets: ["StudioProtocol"]),
        .library(name: "StudioSecurity", targets: ["StudioSecurity"]),
        .library(name: "StudioTransport", targets: ["StudioTransport"]),
        .library(name: "StudioCodec", targets: ["StudioCodec"]),
        .library(name: "StudioAppearance", targets: ["StudioAppearance"]),
    ],
    targets: [
        .target(name: "StudioClock"),
        .target(name: "StudioProtocol"),
        .target(name: "StudioSecurity", dependencies: ["StudioProtocol"]),
        .target(name: "StudioTransport", dependencies: ["StudioProtocol", "StudioSecurity", "StudioClock"]),
        .target(name: "StudioCodec", dependencies: ["StudioProtocol"]),
        .target(name: "StudioAppearance"),
        .testTarget(name: "StudioClockTests", dependencies: ["StudioClock"]),
        .testTarget(name: "StudioProtocolTests", dependencies: ["StudioProtocol"]),
        .testTarget(name: "StudioSecurityTests", dependencies: ["StudioSecurity", "StudioProtocol"]),
        .testTarget(name: "StudioTransportTests", dependencies: ["StudioTransport", "StudioSecurity", "StudioProtocol"]),
        .testTarget(name: "StudioCodecTests", dependencies: ["StudioCodec", "StudioProtocol"]),
        .testTarget(name: "StudioAppearanceTests", dependencies: ["StudioAppearance"]),
        .testTarget(name: "StudioKitIntegrationTests",
                    dependencies: ["StudioCodec", "StudioTransport", "StudioSecurity", "StudioProtocol", "StudioClock"]),
    ]
)
