//
//  IdentityTrustTests.swift
//  StudioSecurityTests
//

import Foundation
import Testing
@testable import StudioSecurity

struct IdentityTrustTests {
    @Test func identityPersistsAcrossLoads() throws {
        let store = InMemorySecureStore()
        let first = try DeviceIdentity.loadOrCreate(in: store)
        let second = try DeviceIdentity.loadOrCreate(in: store)
        #expect(first.publicKey == second.publicKey)
        #expect(first.publicKey.count == 32)
    }

    @Test func corruptIdentityIsReplaced() throws {
        let store = InMemorySecureStore()
        try store.set(Data([1, 2, 3]), for: DeviceIdentity.account)
        let identity = try DeviceIdentity.loadOrCreate(in: store)
        #expect(try store.data(for: DeviceIdentity.account)?.count == 32)
        #expect(identity.publicKey.count == 32)
    }

    @Test func fingerprintFormat() {
        let fp = DeviceIdentity.fingerprint(of: Data(repeating: 0, count: 32))
        #expect(fp.count == 14) // "AABB-CCDD-EEFF"
        #expect(fp.split(separator: "-").count == 3)
    }

    @Test func trustLifecycle() throws {
        let trust = TrustStore(store: InMemorySecureStore())
        let ipad = DeviceIdentity.ephemeral().publicKey
        #expect(!trust.isTrusted(ipad))
        try trust.trust(TrustedDevice(publicKey: ipad, name: "iPad"))
        try trust.trust(TrustedDevice(publicKey: ipad, name: "iPad renamed")) // no duplicates
        #expect(trust.isTrusted(ipad))
        #expect(trust.devices.count == 1)
        #expect(trust.devices.first?.name == "iPad renamed")
        try trust.revoke(ipad)
        #expect(!trust.isTrusted(ipad))
    }

    @Test func corruptTrustListMeansNobodyIsTrusted() throws {
        let store = InMemorySecureStore()
        try store.set(Data("garbage".utf8), for: TrustStore.account)
        #expect(TrustStore(store: store).devices.isEmpty)
    }
}
