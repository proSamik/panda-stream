//
//  TrustStore.swift
//  StudioSecurity
//
//  Devices the user has explicitly paired with (after comparing the pairing code).
//  Only trusted iPads can start a capture on the Mac; only trusted Macs are
//  connected to automatically on the iPad.
//

import Foundation

public struct TrustedDevice: Codable, Sendable, Hashable, Identifiable {
    public var id: Data { publicKey }
    public let publicKey: Data
    public var name: String
    public let pairedAt: Date

    public var fingerprint: String { DeviceIdentity.fingerprint(of: publicKey) }

    public init(publicKey: Data, name: String, pairedAt: Date = .now) {
        self.publicKey = publicKey
        self.name = name
        self.pairedAt = pairedAt
    }
}

public final class TrustStore: @unchecked Sendable {
    static let account = "trusted-devices.v1"

    private let store: any SecureStore
    private let lock = NSLock()

    public init(store: any SecureStore) {
        self.store = store
    }

    public var devices: [TrustedDevice] {
        lock.withLock { load() }
    }

    public func isTrusted(_ publicKey: Data) -> Bool {
        devices.contains { $0.publicKey == publicKey }
    }

    public func trust(_ device: TrustedDevice) throws {
        try lock.withLock {
            var all = load().filter { $0.publicKey != device.publicKey }
            all.append(device)
            try save(all)
        }
    }

    public func revoke(_ publicKey: Data) throws {
        try lock.withLock { try save(load().filter { $0.publicKey != publicKey }) }
    }

    private func load() -> [TrustedDevice] {
        guard let data = try? store.data(for: Self.account) else { return [] }
        return (try? JSONDecoder().decode([TrustedDevice].self, from: data)) ?? []
    }

    private func save(_ devices: [TrustedDevice]) throws {
        try store.set(try JSONEncoder().encode(devices), for: Self.account)
    }
}
