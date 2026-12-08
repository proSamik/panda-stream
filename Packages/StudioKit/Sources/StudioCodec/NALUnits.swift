//
//  NALUnits.swift
//  StudioCodec
//
//  Length-prefixed (AVCC/HVCC, 4-byte big-endian) NAL unit helpers shared by the
//  encoder (prepend parameter sets) and decoder (split them off again).
//

import CoreMedia
import Foundation
import StudioProtocol

enum NALUnits {
    static let lengthSize = 4

    /// Splits an access unit into NAL units. Returns `nil` if any length is inconsistent.
    static func split(_ data: Data) -> [Data]? {
        var units: [Data] = []
        var index = data.startIndex
        while index < data.endIndex {
            guard data.endIndex - index >= lengthSize else { return nil }
            let length = data[index ..< index + lengthSize].reduce(0) { ($0 << 8) | Int($1) }
            index += lengthSize
            guard length > 0, data.endIndex - index >= length else { return nil }
            units.append(Data(data[index ..< index + length]))
            index += length
        }
        return units
    }

    static func join<S: Sequence>(_ units: S) -> Data where S.Element == Data {
        var out = Data()
        for unit in units {
            out.append(contentsOf: withUnsafeBytes(of: UInt32(unit.count).bigEndian) { Array($0) })
            out.append(unit)
        }
        return out
    }

    /// True for VPS/SPS/PPS.
    static func isParameterSet(_ unit: Data, codec: VideoCodec) -> Bool {
        guard let first = unit.first else { return false }
        switch codec {
        case .h264: return [7, 8].contains(first & 0x1F)
        case .hevc: return [32, 33, 34].contains((first >> 1) & 0x3F)
        }
    }

    /// Parameter sets of a format description, in decoder order.
    static func parameterSets(of format: CMFormatDescription, codec: VideoCodec) -> [Data] {
        var count = 0
        let countStatus: OSStatus = switch codec {
        case .h264: CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                                        parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                                        nalUnitHeaderLengthOut: nil)
        case .hevc: CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                                        parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                                        nalUnitHeaderLengthOut: nil)
        }
        guard countStatus == noErr else { return [] }
        return (0 ..< count).compactMap { index in
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status: OSStatus = switch codec {
            case .h264: CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                                                                            parameterSetSizeOut: &size, parameterSetCountOut: nil,
                                                                            nalUnitHeaderLengthOut: nil)
            case .hevc: CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                                                                            parameterSetSizeOut: &size, parameterSetCountOut: nil,
                                                                            nalUnitHeaderLengthOut: nil)
            }
            guard status == noErr, let pointer else { return nil }
            return Data(bytes: pointer, count: size)
        }
    }

    /// Builds a format description from parameter sets received over the wire.
    static func formatDescription(from sets: [Data], codec: VideoCodec) -> CMVideoFormatDescription? {
        guard !sets.isEmpty, sets.allSatisfy({ !$0.isEmpty }) else { return nil }
        let joined = sets.reduce(into: [UInt8]()) { $0 += $1 }
        let sizes = sets.map(\.count)
        return joined.withUnsafeBufferPointer { buffer -> CMVideoFormatDescription? in
            guard let base = buffer.baseAddress else { return nil }
            var offset = 0
            let pointers = sizes.map { size -> UnsafePointer<UInt8> in
                defer { offset += size }
                return base + offset
            }
            var format: CMFormatDescription?
            let status: OSStatus = switch codec {
            case .h264: CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: sets.count,
                                                                             parameterSetPointers: pointers, parameterSetSizes: sizes,
                                                                             nalUnitHeaderLength: Int32(lengthSize), formatDescriptionOut: &format)
            case .hevc: CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: sets.count,
                                                                             parameterSetPointers: pointers, parameterSetSizes: sizes,
                                                                             nalUnitHeaderLength: Int32(lengthSize), extensions: nil,
                                                                             formatDescriptionOut: &format)
            }
            return status == noErr ? format : nil
        }
    }
}
