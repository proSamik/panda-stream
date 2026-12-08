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

enum Log {
    static let subsystem = "app.studiodesk.StudioKit"
    static let transport = Logger(subsystem: subsystem, category: "transport")
}
