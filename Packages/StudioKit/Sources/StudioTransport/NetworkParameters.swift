//
//  NetworkParameters.swift
//  StudioTransport
//
//  Network.framework parameters for both channels, defined once.
//

import Network
import os
import StudioProtocol

enum NetworkParameters {
    /// TCP control: Nagle off so a tap reaches the Mac immediately; peer-to-peer (AWDL) allowed.
    static func control() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    /// UDP media: interactive-video service class for Wi-Fi QoS; peer-to-peer allowed.
    static func media() -> NWParameters {
        let parameters = NWParameters.udp
        parameters.serviceClass = .interactiveVideo
        parameters.includePeerToPeer = true
        return parameters
    }
}

/// Compares peer addresses the way a human would: Wi-Fi/peer-to-peer links report the same
/// iPad as `fe80::1%en0`, `fe80::1` or `::ffff:192.168.1.5` depending on the socket.
enum HostAddress {
    static func key(_ host: NWEndpoint.Host) -> String {
        var text: String
        switch host {
        case let .ipv4(address): text = "\(address)"
        case let .ipv6(address): text = "\(address)"
        case let .name(name, _): text = name
        @unknown default: text = "\(host)"
        }
        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }   // drop interface scope
        if text.lowercased().hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }    // IPv4-mapped IPv6
        return text.lowercased()
    }
}

enum Log {
    static let subsystem = "app.studiodesk.StudioKit"
    static let transport = Logger(subsystem: subsystem, category: "transport")
}
