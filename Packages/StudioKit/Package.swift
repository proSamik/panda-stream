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
    ],
    targets: [
        .target(name: "StudioClock"),
        .target(name: "StudioProtocol"),
        .target(name: "StudioSecurity", dependencies: ["StudioProtocol"]),
        .testTarget(name: "StudioClockTests", dependencies: ["StudioClock"]),
        .testTarget(name: "StudioProtocolTests", dependencies: ["StudioProtocol"]),
        .testTarget(name: "StudioSecurityTests", dependencies: ["StudioSecurity", "StudioProtocol"]),
    ]
)
