//
//  ProtocolConstants.swift
//  StudioProtocol
//
//  Every magic number of the wire protocol, defined once.
//  Any change to the wire format MUST bump `ProtocolConstants.version`
//  and update docs/BRIEF.md (rule 2 of the brief).
//

public enum ProtocolConstants {
    /// Wire protocol version. Mismatched builds refuse to talk to each other.
    /// v2: Mac camera + microphone streams, device lists, system-audio switch, source thumbnails.
    public static let version: UInt8 = 2

    /// `"SD"` — first two bytes of every media datagram.
    public static let magic: UInt16 = 0x5344

    /// Fixed size of the media datagram header, in bytes.
    public static let mediaHeaderSize = 24

    /// Largest datagram payload (ciphertext + tag), chosen so no datagram is split by Wi-Fi.
    public static let maxDatagramPayload = 1_200

    /// Upper bound on fragments per frame (≈ 4.7 MB). Protects the receiver from memory blow-ups
    /// caused by a corrupted or malicious `fragCount`.
    public static let maxFragmentsPerFrame: UInt16 = 4_000

    /// Frames the receiver keeps in flight before evicting the oldest (newest frame wins).
    public static let maxFramesInFlight = 3

    /// Largest control message accepted on the TCP channel (cursor PNGs are the biggest).
    public static let maxControlMessageSize = 1 << 20

    /// Bonjour service type advertised by the Mac sender for the control channel.
    /// Media flows over UDP on a port negotiated inside the encrypted control channel.
    public static let bonjourControlService = "_studiodesk-ctl._tcp"
}
