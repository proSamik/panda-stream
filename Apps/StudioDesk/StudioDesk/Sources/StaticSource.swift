//
//  StaticSource.swift
//  StudioDesk
//
//  Colour, text and image layers ("Be right back", lower thirds, logos).
//  Rendered into a BGRA pixel buffer ONCE when their content changes — never per frame.
//

import CoreGraphics
import CoreText
import CoreVideo
import Foundation

nonisolated final class StaticSource: VideoSource, @unchecked Sendable {
    private let frame: LatestFrame = LatestFrame()

    init(content: StaticContent, size: CGSize = CGSize(width: 1_920, height: 1_080)) {
        if let buffer = Self.render(content, size: size) {
            frame.store(SourceFrame(pixelBuffer: buffer, ptsMicros: 0))
        }
    }

    func latestFrame() -> SourceFrame? { frame.load() }

    static func render(_ content: StaticContent, size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
                                           kCVPixelBufferMetalCompatibilityKey: true]
        guard CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }

        let rect = CGRect(origin: .zero, size: size)
        context.setFillColor(content.background.cgColor)
        context.fill(rect)
        if let text = content.text, !text.isEmpty {
            draw(text, in: context, size: size, color: content.foreground)
        }
        return buffer
    }

    private static func draw(_ text: String, in context: CGContext, size: CGSize, color: RGBAColor) {
        let font = CTFontCreateWithName("SF Pro Display Semibold" as CFString, size.height * 0.09, nil)
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
        ])
        let line = CTLineCreateWithAttributedString(attributed)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(x: (size.width - bounds.width) / 2 - bounds.minX,
                                       y: (size.height - bounds.height) / 2 - bounds.minY)
        CTLineDraw(line, context)
    }
}
