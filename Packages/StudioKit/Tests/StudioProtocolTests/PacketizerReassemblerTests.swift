//
//  PacketizerReassemblerTests.swift
//  StudioProtocolTests
//
//  Fragment loss, reordering, duplicates, timeouts, replay and forgery.
//

import Foundation
import Testing
@testable import StudioProtocol

struct PacketizerReassemblerTests {
    private let cipher = ChecksumCipher()
    private let interval = 1.0 / 60.0

    private func frames(_ events: [ReassemblerEvent]) -> [ReassembledFrame] {
        events.compactMap { if case let .frame(f) = $0 { f } else { nil } }
    }

    private func needsKeyframe(_ events: [ReassemblerEvent]) -> Bool { events.contains(.keyframeNeeded(.video)) }

    @Test func datagramsNeverExceedLimit() throws {
        var packetizer = Packetizer(cipher: cipher)
        let datagrams = try packetizer.packetize(.pattern(count: 10_000), kind: .video, ptsMicros: 1)
        #expect(datagrams.count == Int((10_000.0 / Double(packetizer.maxChunk)).rounded(.up)))
        for d in datagrams {
            #expect(d.count <= ProtocolConstants.mediaHeaderSize + ProtocolConstants.maxDatagramPayload)
        }
    }

    @Test func sequenceIncreasesPerKind() throws {
        var packetizer = Packetizer(cipher: cipher)
        let v0 = try packetizer.packetize(.pattern(count: 10), kind: .video, ptsMicros: 0)[0]
        let a0 = try packetizer.packetize(.pattern(count: 10), kind: .audio, ptsMicros: 0)[0]
        let v1 = try packetizer.packetize(.pattern(count: 10), kind: .video, ptsMicros: 0)[0]
        #expect(try MediaPacketHeader.parse(datagram: v0).header.frameSeq == 0)
        #expect(try MediaPacketHeader.parse(datagram: a0).header.frameSeq == 0)
        #expect(try MediaPacketHeader.parse(datagram: v1).header.frameSeq == 1)
    }

    @Test func rejectsEmptyFrame() {
        var packetizer = Packetizer(cipher: cipher)
        #expect(throws: PacketizerError.emptyFrame) { try packetizer.packetize(Data(), kind: .video, ptsMicros: 0) }
    }

    @Test func reassemblesInOrderAndShuffled() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let key = Data.pattern(count: 5_000, seed: 1)
        let next = Data.pattern(count: 3_000, seed: 2)

        let d0 = try packetizer.packetize(key, kind: .video, flags: [.keyframe, .parameterSets], ptsMicros: 100)
        let d1 = try packetizer.packetize(next, kind: .video, ptsMicros: 200)

        var out: [ReassembledFrame] = []
        for d in d0 { out += frames(reassembler.ingest(d, nowMicros: 1_000)) }
        for d in d1.reversed() { out += frames(reassembler.ingest(d, nowMicros: 1_001)) }

        #expect(out.map(\.payload) == [key, next])
        #expect(out.map(\.ptsMicros) == [100, 200])
        #expect(out[0].flags == [.keyframe, .parameterSets])
        #expect(reassembler.stats.deliveredFrames == 2)
        #expect(reassembler.stats.droppedFrames == 0)
    }

    @Test func duplicatesAreIgnored() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let d = try packetizer.packetize(.pattern(count: 4_000), kind: .video, flags: .keyframe, ptsMicros: 1)
        var out: [ReassembledFrame] = []
        for datagram in d + d { out += frames(reassembler.ingest(datagram, nowMicros: 10)) }
        #expect(out.count == 1)
    }

    @Test func lostFragmentTimesOutAndRequestsKeyframe() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let key = try packetizer.packetize(.pattern(count: 100), kind: .video, flags: .keyframe, ptsMicros: 0)
        let broken = try packetizer.packetize(.pattern(count: 4_000), kind: .video, ptsMicros: 1)
        let after = try packetizer.packetize(.pattern(count: 100), kind: .video, ptsMicros: 2)

        _ = reassembler.ingest(key[0], nowMicros: 0)
        _ = reassembler.ingest(broken[0], nowMicros: 1_000)          // fragment 1… never arrive
        let expired = reassembler.expire(nowMicros: 1_000 + 40_000)  // > 2 × 16.7 ms
        #expect(needsKeyframe(expired))
        #expect(reassembler.stats.droppedFrames == 1)

        // Non-key frames after loss are discarded until a keyframe arrives.
        let events = reassembler.ingest(after[0], nowMicros: 50_000)
        #expect(frames(events).isEmpty)
        #expect(reassembler.isAwaitingKeyframe(.video))

        let recovery = try packetizer.packetize(.pattern(count: 100), kind: .video, flags: .keyframe, ptsMicros: 3)
        #expect(frames(reassembler.ingest(recovery[0], nowMicros: 60_000)).count == 1)
        #expect(!reassembler.isAwaitingKeyframe(.video))
    }

    @Test func sequenceGapCountsAsLoss() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let f0 = try packetizer.packetize(.pattern(count: 10), kind: .video, flags: .keyframe, ptsMicros: 0)
        _ = try packetizer.packetize(.pattern(count: 10), kind: .video, ptsMicros: 1) // lost entirely
        let f2 = try packetizer.packetize(.pattern(count: 10), kind: .video, ptsMicros: 2)
        _ = reassembler.ingest(f0[0], nowMicros: 0)
        let events = reassembler.ingest(f2[0], nowMicros: 1)
        #expect(needsKeyframe(events))
        #expect(frames(events).isEmpty)
    }

    @Test func atMostThreeFramesInFlight() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        var events: [ReassemblerEvent] = []
        for i in 0 ..< 4 { // first fragment of 4 multi-fragment frames
            let d = try packetizer.packetize(.pattern(count: 3_000), kind: .video, ptsMicros: UInt64(i))
            events += reassembler.ingest(d[0], nowMicros: 0)
        }
        #expect(needsKeyframe(events))
        #expect(reassembler.stats.droppedFrames == 1)
    }

    @Test func staleAndReplayedFramesAreDropped() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let f0 = try packetizer.packetize(.pattern(count: 10), kind: .video, flags: .keyframe, ptsMicros: 0)
        let f1 = try packetizer.packetize(.pattern(count: 10), kind: .video, ptsMicros: 1)
        #expect(frames(reassembler.ingest(f0[0], nowMicros: 0)).count == 1)
        #expect(frames(reassembler.ingest(f1[0], nowMicros: 1)).count == 1)
        #expect(frames(reassembler.ingest(f0[0], nowMicros: 2)).isEmpty) // replay
        #expect(reassembler.stats.rejectedDatagrams == 1)
    }

    @Test func forgedOrTamperedDatagramsAreRejected() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        var d = try packetizer.packetize(.pattern(count: 10), kind: .video, flags: .keyframe, ptsMicros: 0)[0]
        d[ProtocolConstants.mediaHeaderSize] ^= 0xFF // flip a payload bit
        #expect(frames(reassembler.ingest(d, nowMicros: 0)).isEmpty)

        var header = try MediaPacketHeader.parse(datagram: d).header
        header.ptsMicros = 999                        // tamper with authenticated header
        let tampered = header.encoded + d.dropFirst(ProtocolConstants.mediaHeaderSize)
        #expect(frames(reassembler.ingest(tampered, nowMicros: 0)).isEmpty)
        #expect(reassembler.stats.rejectedDatagrams == 2)
    }

    @Test func versionMismatchIsRejected() throws {
        var packetizer = Packetizer(cipher: PassthroughCipher())
        var reassembler = FrameReassembler(cipher: PassthroughCipher(), frameInterval: interval)
        var d = try packetizer.packetize(.pattern(count: 10), kind: .video, flags: .keyframe, ptsMicros: 0)[0]
        d[2] = ProtocolConstants.version &+ 1
        #expect(frames(reassembler.ingest(d, nowMicros: 0)).isEmpty)
        #expect(reassembler.stats.rejectedDatagrams == 1)
    }

    @Test func audioIsDeliveredImmediately() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let aac = Data.pattern(count: 400)
        let d = try packetizer.packetize(aac, kind: .audio, ptsMicros: 42)
        let out = frames(reassembler.ingest(d[0], nowMicros: 0))
        #expect(out.first?.payload == aac)
        #expect(out.first?.kind == .audio)
    }

    @Test func bindDatagramsAreNotMedia() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let d = try packetizer.packetize(.pattern(count: 8), kind: .bind, ptsMicros: 0)
        #expect(frames(reassembler.ingest(d[0], nowMicros: 0)).isEmpty)
    }

    @Test func screenAndCameraReassembleIndependently() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let screen = Data.pattern(count: 3_000, seed: 1), camera = Data.pattern(count: 2_500, seed: 2)
        // Same sequence numbers on both streams must not collide.
        let s0 = try packetizer.packetize(screen, kind: .video, flags: .keyframe, ptsMicros: 1)
        let c0 = try packetizer.packetize(camera, kind: .cameraVideo, flags: .keyframe, ptsMicros: 2)
        var out: [ReassembledFrame] = []
        for d in zip(s0, c0).flatMap({ [$0, $1] }) + s0.dropFirst(c0.count) + c0.dropFirst(s0.count) {
            out += frames(reassembler.ingest(d, nowMicros: 0))
        }
        #expect(out.count == 2)
        #expect(out.first { $0.kind == .video }?.payload == screen)
        #expect(out.first { $0.kind == .cameraVideo }?.payload == camera)
    }

    @Test func cameraLossDoesNotStallTheScreen() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        _ = reassembler.ingest(try packetizer.packetize(.pattern(count: 10), kind: .video, flags: .keyframe, ptsMicros: 0)[0], nowMicros: 0)
        _ = reassembler.ingest(try packetizer.packetize(.pattern(count: 10), kind: .cameraVideo, flags: .keyframe, ptsMicros: 0)[0], nowMicros: 0)
        _ = try packetizer.packetize(.pattern(count: 10), kind: .cameraVideo, ptsMicros: 1)          // camera frame lost
        let camera = reassembler.ingest(try packetizer.packetize(.pattern(count: 10), kind: .cameraVideo, ptsMicros: 2)[0], nowMicros: 1)
        #expect(camera.contains(.keyframeNeeded(.cameraVideo)))
        #expect(!camera.contains(.keyframeNeeded(.video)))
        #expect(reassembler.isAwaitingKeyframe(.cameraVideo))
        #expect(!reassembler.isAwaitingKeyframe(.video))
        // The screen keeps flowing.
        let screen = reassembler.ingest(try packetizer.packetize(.pattern(count: 10), kind: .video, ptsMicros: 3)[0], nowMicros: 2)
        #expect(frames(screen).count == 1)
    }

    @Test func micAudioIsDeliveredLikeSystemAudio() throws {
        var packetizer = Packetizer(cipher: cipher)
        var reassembler = FrameReassembler(cipher: cipher, frameInterval: interval)
        let out = frames(reassembler.ingest(try packetizer.packetize(.pattern(count: 300), kind: .micAudio, ptsMicros: 9)[0], nowMicros: 0))
        #expect(out.first?.kind == .micAudio)
    }

    @Test func serialNumberComparisonHandlesWrap() {
        #expect(FrameReassembler.isNewer(1, than: 0))
        #expect(FrameReassembler.isNewer(0, than: UInt32.max))
        #expect(!FrameReassembler.isNewer(UInt32.max, than: 0))
        #expect(!FrameReassembler.isNewer(5, than: 5))
    }

    @Test func lossRatio() {
        var stats = ReassemblerStats()
        stats.deliveredFrames = 98
        stats.droppedFrames = 2
        #expect(stats.lossRatio == 0.02)
    }
}
