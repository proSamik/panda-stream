//
//  HostAddressTests.swift
//  StudioTransportTests
//
//  The UDP bind must match the control connection's host even when the OS reports
//  the same device in a different textual form — but never match a different device.
//

import Network
import Testing
@testable import StudioTransport

struct HostAddressTests {
    @Test func scopedAndUnscopedIPv6Match() {
        #expect(HostAddress.key(NWEndpoint.Host("fe80::1c2b:3aff:fe4d:5e6f%en0"))
                == HostAddress.key(NWEndpoint.Host("fe80::1c2b:3aff:fe4d:5e6f")))
    }

    @Test func ipv4MappedMatchesIPv4() {
        #expect(HostAddress.key(NWEndpoint.Host("::ffff:192.168.1.23")) == HostAddress.key(NWEndpoint.Host("192.168.1.23")))
    }

    @Test func differentDevicesNeverMatch() {
        #expect(HostAddress.key(NWEndpoint.Host("192.168.1.23")) != HostAddress.key(NWEndpoint.Host("192.168.1.24")))
        #expect(HostAddress.key(NWEndpoint.Host("fe80::1%en0")) != HostAddress.key(NWEndpoint.Host("fe80::2%en0")))
    }
}
