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
    ],
    targets: [
        .target(name: "StudioClock"),
        .target(name: "StudioProtocol"),
        .testTarget(name: "StudioClockTests", dependencies: ["StudioClock"]),
        .testTarget(name: "StudioProtocolTests", dependencies: ["StudioProtocol"]),
    ]
)
