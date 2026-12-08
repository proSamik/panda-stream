//
//  MacBrowser.swift
//  StudioTransport
//
//  iPad side: discovers StudioSender Macs on the local network (Wi-Fi or peer-to-peer).
//  No IP address is ever typed.
//

import Foundation
import Network
import StudioProtocol

public struct DiscoveredMac: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public let name: String
    public let endpoint: NWEndpoint
}

public final class MacBrowser: @unchecked Sendable {
    private let queue = DispatchQueue(label: "studiodesk.browser")
    private var browser: NWBrowser?

    /// Delivered on the main queue.
    public var onChange: (@MainActor @Sendable ([DiscoveredMac]) -> Void)?
    public var onError: (@MainActor @Sendable (String) -> Void)?

    public init() {}

    public func start() {
        queue.async { [self] in
            guard browser == nil else { return }
            let descriptor = NWBrowser.Descriptor.bonjour(type: ProtocolConstants.bonjourControlService, domain: nil)
            let browser = NWBrowser(for: descriptor, using: NetworkParameters.control())
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let macs = results.compactMap { result -> DiscoveredMac? in
                    guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                    return DiscoveredMac(name: name, endpoint: result.endpoint)
                }.sorted { $0.name < $1.name }
                let handler = self?.onChange
                Task { @MainActor in handler?(macs) }
            }
            browser.stateUpdateHandler = { [weak self] state in
                guard case let .failed(error) = state else { return }
                let handler = self?.onError
                Task { @MainActor in handler?(error.localizedDescription) }
            }
            browser.start(queue: queue)
            self.browser = browser
        }
    }

    public func stop() {
        queue.async { [self] in
            browser?.cancel()
            browser = nil
        }
    }
}
